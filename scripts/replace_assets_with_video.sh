#!/usr/bin/env bash
# 用提供的绿幕视频重新生成 MonsterDeleter 的动画序列帧素材。
# 用法: ./scripts/replace_assets_with_video.sh [视频路径]
# 依赖: ffmpeg（系统 PATH，或 Python 包 imageio-ffmpeg 提供的二进制）

set -euo pipefail

VIDEO="${1:-/Users/zhangsongran/Desktop/58a84853218a82ef1c311bdf79329d7e.mp4}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ASSETS="$ROOT/assets"

if [[ ! -f "$VIDEO" ]]; then
  echo "ERROR: video not found: $VIDEO" >&2
  exit 1
fi

if command -v ffmpeg >/dev/null 2>&1; then
  FFM="$(command -v ffmpeg)"
elif PYTHONPATH=/tmp/ffpkg python3 -c 'import imageio_ffmpeg' 2>/dev/null; then
  FFM="$(PYTHONPATH=/tmp/ffpkg python3 -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')"
else
  echo "ERROR: ffmpeg not found. Install ffmpeg or: pip install --target /tmp/ffpkg imageio-ffmpeg" >&2
  exit 1
fi

echo "video : $VIDEO"
echo "ffmpeg: $FFM"
echo "assets: $ASSETS"

# 裁剪区域：去掉左上/右下抖音水印，保留完整黑猫主体
CROP="crop=440:550:430:130"
KEY="colorkey=0x00FF00:0.28:0.12"
SCALE="scale=200:250"

names=("走路动效" "指着文件" "踹文件动效" "爆炸" "雷欧登场" "出场飞行动效")
i=0
for name in "${names[@]}"; do
  start="$(python3 -c "print($i * 2.5)")"
  "$FFM" -hide_banner -loglevel error -ss "$start" -t 2.5 -i "$VIDEO" \
    -vf "fps=6,$CROP,$KEY,$SCALE,tile=5x3" \
    -frames:v 1 -pix_fmt rgba -y "$ASSETS/${name}_spritesheet_transparent.png"
  echo "  [OK] ${name}_spritesheet_transparent.png  (t=${start}s)"
  i=$((i + 1))
done

"$FFM" -hide_banner -loglevel error -ss 5 -i "$VIDEO" \
  -filter_complex "[0:v]$CROP,$KEY,scale=600:-1[cat];color=c=0x1c1c1e:s=1280x720:d=1[bg];[bg][cat]overlay=(W-w)/2:(H-h)/2" \
  -frames:v 1 -y "$ASSETS/选择界面/选择界面.png"
echo "  [OK] 选择界面/选择界面.png"

PYTHONPATH="/tmp/ffpkg${PYTHONPATH:+:$PYTHONPATH}" python3 - <<'PY'
import os, sys
from PIL import Image
root = os.path.join(os.getcwd(), "assets")
names = ["走路动效", "指着文件", "踹文件动效", "爆炸", "雷欧登场", "出场飞行动效"]
ok = True
for n in names:
    p = os.path.join(root, n + "_spritesheet_transparent.png")
    im = Image.open(p)
    expect = (1000, 750)
    mode_ok = im.mode == "RGBA"
    size_ok = im.size == expect
    print(f"  CHECK {n}: mode={im.mode} size={im.size} -> {'OK' if mode_ok and size_ok else 'FAIL'}")
    ok &= mode_ok and size_ok
if not ok:
    sys.exit(1)
print("ALL SPRITESHEETS OK")
PY
