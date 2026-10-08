# Mehrsunai NVR customer deployment kit

Offline installers for Mehrsunai NVR on Linux and Windows. Everything the
customer needs is bundled in one file, so the target machine needs no internet
access for the install itself.

| Target | Package | Installer |
| --- | --- | --- |
| Linux | `mehrsunai-nvr-<version>-linux.run` | `sudo ./mehrsunai-nvr-<version>-linux.run` |
| Windows | `mehrsunai-nvr-<version>-windows.zip` | `install.bat` inside the extracted folder |

The Windows installer uses Docker Desktop with the WSL2 backend and runs the
same Linux container image.

## Contents of this folder

| File | Purpose |
| --- | --- |
| `build-package.sh` | Builds the Linux `.run` and Windows `.zip` on the dev machine |
| `docker-compose.yml` | Frigate plus an eclipse-mosquitto broker |
| `docker-compose.nvidia.yml` | GPU override for Linux hosts |
| `docker-compose.nvidia.windows.yml` | GPU override for Docker Desktop on Windows |
| `.env.example`, `config.yml.example` | Templates copied by the installers |
| `install.sh`, `mehrsunai` | Linux installer and management command |
| `install.bat`, `install.ps1`, `mehrsunai.cmd`, `mehrsunai.ps1` | Windows installer and management command |

## Building the packages (dev machine)

Build the Frigate image first (`make local`), then run:

```bash
./build-package.sh <version> <cpu-image|-> [nvidia-image]
```

Examples:

```bash
# CPU and NVIDIA variants in one package
./build-package.sh 1.0.0 mehrsunai-nvr:1.0.0-cpu mehrsunai-nvr:1.0.0-nvidia

# NVIDIA only (smaller; the installer fails on machines without an NVIDIA GPU)
./build-package.sh 1.0.0 - mehrsunai-nvr:1.0.0-nvidia
```

Output goes to `dist/` (ignored by git), each file with a `.sha256`. A package
with one image is about 4.4 GB. Optional offline Linux packages can be placed in
`debs/docker/` and `debs/nvidia/` before building.

## Installing on Windows

### Prerequisites

1. Windows 10 (22H2) or 11, 64-bit, virtualization enabled in the BIOS.
2. At least 16 GB of RAM and a large disk for recordings.
3. The current NVIDIA driver. `nvidia-smi` in PowerShell must list the GPU.
4. Docker Desktop with the WSL2 backend. Start it and wait until it reports
   "Engine running". In Settings > General, enable "Start Docker Desktop when
   you sign in" so the NVR returns after a reboot.

### Steps

1. Copy the zip to the PC and verify it:
   `Get-FileHash .\mehrsunai-nvr-<version>-windows.zip` must match the
   `.sha256` file.
2. Extract the zip and double-click `install.bat`. Accept the administrator
   prompt.
3. Answer the prompts: recordings folder, camera RTSP URL (can be left empty),
   camera password.
4. The installer loads the image. This step prints nothing for 5 to 20 minutes
   because `docker load` is silent. Do not close the window.
5. Open https://localhost:8971, accept the certificate warning and log in as
   `admin`.

Files are installed to `C:\Mehrsunai`. The config is
`C:\Mehrsunai\config\config.yml`.

### Admin password

The installer prints it at the end. If it did not, or you missed it, run this
in Command Prompt:

```
docker logs mehrsunai 2>&1 | findstr /i password
```

Or use `C:\Mehrsunai\mehrsunai.cmd password` (fixed in this kit; packages built
before commit `19603ce38` fail here with a PowerShell `NativeCommandError`).

### Management

```
C:\Mehrsunai\mehrsunai.cmd status|logs|start|stop|restart|password|backup|update|uninstall
```

After editing `config.yml`, run `docker restart mehrsunai`. After editing
`.env`, run `cd C:\Mehrsunai` then `docker compose up -d`, because a plain
restart does not reload `.env`.

## Installing on Linux

```bash
sudo ./mehrsunai-nvr-<version>-linux.run
```

The installer detects an NVIDIA GPU and picks the matching image. Manage it with
the `mehrsunai` command.

## Camera setup

Add cameras in `config.yml` (or the UI). A 404 "Server returned 404 Not Found"
in the logs means the camera is reachable but the stream path is wrong. Test
the URL in VLC first. Common paths:

| Brand | Path |
| --- | --- |
| Hikvision | `/Streaming/Channels/101` (main), `/Streaming/Channels/102` (sub) |
| Dahua, Amcrest | `/cam/realmonitor?channel=1&subtype=0` (main), `subtype=1` (sub) |
| Reolink | `/h264Preview_01_main`, `/h264Preview_01_sub` |
| TP-Link Tapo | `/stream1` (main), `/stream2` (sub) |
| Uniview | `/media/video1` |

Keep the camera password out of the YAML: write `{FRIGATE_RTSP_PASSWORD}` in
the URL and set `FRIGATE_RTSP_PASSWORD=` in `C:\Mehrsunai\.env`. URL-encode
special characters (`@` becomes `%40`).

Use `fps: 5` for `detect`. Higher values only add load. Set `detect` width and
height to the sub-stream resolution.

## GPU object detection (NVIDIA)

The `tensorrt` detector in this repo is for Jetson only. On a desktop NVIDIA GPU
use the ONNX detector, which runs on CUDA in the NVIDIA image. The image does
not ship an ONNX model, so one must be exported once.

### 1. Export the model

Run this in Command Prompt (not PowerShell) on a PC with Docker and internet.
Nothing is installed on Windows; it runs in a throwaway container and writes
`yolov9-t.onnx` into the config folder. It takes 10 to 15 minutes and downloads
about 3 GB.

```
docker run --rm -v C:\Mehrsunai\config\model_cache:/out python:3.11 bash -c "apt-get update -qq && apt-get install -y -qq git wget libgl1 libglib2.0-0 && git clone -q https://github.com/WongKinYiu/yolov9.git /yolov9 && cd /yolov9 && pip install -q torch==2.5.1 torchvision==0.20.1 --index-url https://download.pytorch.org/whl/cpu && pip install -q -r requirements.txt onnx onnxruntime 'numpy<2' onnxsim && wget -q -O yolov9-t.pt https://github.com/WongKinYiu/yolov9/releases/download/v0.1/yolov9-t-converted.pt && python3 export.py --weights ./yolov9-t.pt --imgsz 320 --simplify --include onnx && cp yolov9-t.onnx /out/"
```

Notes:

- PyTorch is pinned to 2.5.1. Newer versions refuse to load the YOLOv9 weights
  (`Weights only load failed ... DetectionModel`).
- apt warnings about signature verification and `debconf` frontends are
  harmless.
- Success ends with `ONNX: export success` and a 7.8 MB `yolov9-t.onnx`.
- To avoid the download on each customer PC, copy the finished `.onnx` file
  to `C:\Mehrsunai\config\model_cache\` on the other machines.

### 2. Configure the model

Add this top-level block to `config.yml`:

```yaml
models:
  - devices:
      - onnx
    path: /config/model_cache/yolov9-t.onnx
    model_type: yolo-generic
    width: 320
    height: 320
    input_tensor: nchw
    input_dtype: float
```

`input_tensor: nchw` and `input_dtype: float` are required. Without them the
detector crashes on warmup with `Unexpected input data type. Actual:
(tensor(uint8)) , expected: (tensor(float))`.

Do not add the `models:` block before the file exists. The detector then
crash-loops with `NO_SUCHFILE ... File doesn't exist`. Without a `models:`
block Frigate uses the CPU detector.

### 3. GPU video decoding

Add `hwaccel_args: preset-nvidia-h264` (or `preset-nvidia-h265`) under the
camera's `ffmpeg:` section. Otherwise ffmpeg decodes on the CPU.

### Verify

```
docker restart mehrsunai
docker logs mehrsunai 2>&1 | findstr /i "onnx"
docker exec mehrsunai nvidia-smi
```

Expected log lines: `ONNX: loading /config/model_cache/yolov9-t.onnx` and
`Loaded ModelTypeEnum.yologeneric model on CUDA`, with no traceback. In
`nvidia-smi`, the `ffmpeg` process appears and GPU memory use rises.

If the GPU is not used at all:

- `docker inspect mehrsunai --format "{{.HostConfig.DeviceRequests}}"` must show
  an nvidia request, not `[]`.
- `.env` must contain
  `COMPOSE_FILE=docker-compose.yml;docker-compose.nvidia.windows.yml`.
- Recreate from the install folder without `-f`:
  `cd C:\Mehrsunai` then `docker compose up -d --force-recreate`.
- The UI note "CUDA is configured, but the hardware probe did not report it"
  can be shown even while decoding runs on the GPU. Trust `nvidia-smi`.

## Face recognition

Face recognition is global and disabled by default. Add:

```yaml
face_recognition:
  enabled: true
  model_size: large
```

- `large` is the accurate ArcFace model and uses the GPU. `small` is a
  lighter CPU model.
- The first start downloads the face models from GitHub, so the PC needs
  internet once. They are then cached in `config\model_cache` and work offline.
- Frigate must first detect a `person`, so keep `person` in `objects: track`.
- Go to the UI **Face Library**, use **Add Face**, and upload 5 to 10 clear,
  front-facing photos per person. Assign good detections from the **Train**
  tab over time. Avoid blurry, dark, infrared or sunglasses images.
- Recognition runs on the `detect` stream. A low-resolution sub-stream makes
  faces small and hard to recognize. Mount the camera so faces are large, or
  use a higher-resolution stream for `detect`.

The key is spelled `face_recognition`. A typo such as `face_recognation` fails
validation with `Extra inputs are not permitted`.

## Complete working example

This is a tested single-camera config for an NVIDIA GPU with face recognition
(`C:\Mehrsunai\config\config.yml`):

```yaml
mqtt:
  host: mqtt

auth:
  enabled: true

models:
  - devices:
      - onnx
    path: /config/model_cache/yolov9-t.onnx
    model_type: yolo-generic
    width: 320
    height: 320
    input_tensor: nchw
    input_dtype: float

objects:
  track:
    - person
    - car
  filters:
    person:
      min_area: 5000
      max_area: 100000
      threshold: 0.7

record:
  enabled: true
  alerts:
    retain:
      days: 5
  detections:
    retain:
      days: 5
  continuous:
    days: 0
  motion:
    days: 0

snapshots:
  enabled: true
  retain:
    default: 10

face_recognition:
  enabled: true
  model_size: large

cameras:
  front_door:
    ffmpeg:
      hwaccel_args: preset-nvidia-h264
      inputs:
        - path: rtsp://admin:{FRIGATE_RTSP_PASSWORD}@192.168.100.115:554/cam/realmonitor?channel=1&subtype=1
          roles:
            - detect
            - record
    detect:
      enabled: true
      width: 1280
      height: 720
      fps: 5
    objects:
      track:
        - person
        - car

version: 0.19-0
```

A camera-level `objects: track` list overrides the global list for that
camera. Do not repeat `detect:` at the top level as well as under the camera.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| Installer sits after `Variant: nvidia` | `docker load` is running silently (5 to 20 minutes). Wait. `docker system df` shows images growing |
| `NativeCommandError ... read-only root` at the end of the install | Old `install.ps1` password lookup. The stack is running; get the password with the command above |
| `Docker Desktop is not running` | Start Docker Desktop and wait for "Engine running" |
| Camera shows `404 Not Found` | Wrong stream path, see Camera setup |
| `Config Validation Errors ... Extra inputs are not permitted` | A misspelled or unknown key; the message names the line |
| CPU high, GPU idle | Check `models:` file exists, `hwaccel_args` is set and the container has the GPU (see Verify) |
| `docker stats` CPU vs Task Manager | Task Manager includes WSL and Docker overhead; `docker stats` shows the container itself |
