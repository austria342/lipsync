#!/bin/bash
# Wrap · Add Character server — ComfyUI + Wan 2.2 Animate 14B (fp8), official ComfyUI template.
# Runs at every pod start. First start installs into /workspace (kept on the network volume);
# later starts only check and launch ComfyUI, so they are ready in a couple of minutes.
W=/workspace; C=$W/ComfyUI; M=$C/models; V=$W/venv; N=$C/custom_nodes
export PIP_ROOT_USER_ACTION=ignore
log(){ echo "[$(date +%T)] $*"; }
notorch(){ grep -viE '^(torch|torchvision|torchaudio)([<>=~ ;].*)?$' "$@"; }   # keep the image's own PyTorch

log "start"
[ -f $C/main.py ] || git clone -q --depth 1 https://github.com/comfyanonymous/ComfyUI $C
mkdir -p $N
for r in kijai/ComfyUI-KJNodes Fannovel16/comfyui_controlnet_aux kijai/ComfyUI-segment-anything-2 Kosinkadink/ComfyUI-VideoHelperSuite; do
  d=$N/${r#*/}; [ -d $d ] || git clone -q --depth 1 https://github.com/$r $d
done
# Chunked upload route for the Add Character page (big phone videos through the RunPod proxy).
mkdir -p $N/wrap_upload
cat > $N/wrap_upload/__init__.py <<'PY'
import os, re
from aiohttp import web
from server import PromptServer
import folder_paths

@PromptServer.instance.routes.post("/wrap/upload_chunk")
async def wrap_upload_chunk(request):
    q = request.rel_url.query
    name = os.path.basename(q.get("name", ""))
    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,120}", name):
        return web.json_response({"error": "bad name"}, status=400)
    offset = int(q.get("offset", "0"))
    path = os.path.join(folder_paths.get_input_directory(), name)
    have = os.path.getsize(path) if os.path.exists(path) else 0
    if offset and have != offset:
        return web.json_response({"error": "offset mismatch", "size": have}, status=409)
    data = await request.read()
    with open(path, "ab" if offset else "wb") as f:
        f.write(data)
    return web.json_response({"name": name, "size": os.path.getsize(path)})

NODE_CLASS_MAPPINGS = {}
PY

if [ ! -f $W/.ac_venv_ok ]; then
  log "installing python packages (first start only)"
  rm -rf $V && python -m venv --system-site-packages $V
  notorch $C/requirements.txt > /tmp/r1.txt
  cat $N/ComfyUI-KJNodes/requirements.txt $N/comfyui_controlnet_aux/requirements.txt $N/ComfyUI-VideoHelperSuite/requirements.txt | notorch > /tmp/r2.txt
  $V/bin/pip install -q -r /tmp/r1.txt -r /tmp/r2.txt && touch $W/.ac_venv_ok
fi

get(){  # folder file url
  mkdir -p $M/$1; f=$M/$1/$2
  [ -s $f ] && return
  log "downloading $2"
  curl -sSL -C - --retry 10 --retry-delay 3 -o $f.part "$3" && mv $f.part $f
}
H=https://huggingface.co
get diffusion_models Wan2_2-Animate-14B_fp8_e4m3fn_scaled_KJ.safetensors $H/Kijai/WanVideo_comfy_fp8_scaled/resolve/main/Wan22Animate/Wan2_2-Animate-14B_fp8_e4m3fn_scaled_KJ.safetensors &
get text_encoders umt5_xxl_fp8_e4m3fn_scaled.safetensors $H/Comfy-Org/Wan_2.1_ComfyUI_repackaged/resolve/main/split_files/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors &
get clip_vision clip_vision_h.safetensors $H/Comfy-Org/Wan_2.1_ComfyUI_repackaged/resolve/main/split_files/clip_vision/clip_vision_h.safetensors &
get loras lightx2v_I2V_14B_480p_cfg_step_distill_rank64_bf16.safetensors $H/Kijai/WanVideo_comfy/resolve/main/Lightx2v/lightx2v_I2V_14B_480p_cfg_step_distill_rank64_bf16.safetensors &
get loras WanAnimate_relight_lora_fp16.safetensors $H/Kijai/WanVideo_comfy/resolve/main/LoRAs/Wan22_relight/WanAnimate_relight_lora_fp16.safetensors &
get vae wan_2.1_vae.safetensors $H/Comfy-Org/Wan_2.2_ComfyUI_Repackaged/resolve/main/split_files/vae/wan_2.1_vae.safetensors &
wait
log "models ready"

pkill -f "main.py --listen" 2>/dev/null
cd $C && exec $V/bin/python main.py --listen 0.0.0.0 --port 8188 --enable-cors-header '*'
