#!/bin/sh
# Достаёт исходные (зелёные) ролики и картинки из истории git в build/look/src.
set -e
cd "$(dirname "$0")/../.."
FROM=367e09a0
S=build/look/src
mkdir -p $S/v $S/j $S/glass $S/i3d $S/onb
git ls-tree -r --name-only $FROM Markaryan/DemoRenders Markaryan/Assets.xcassets | while read -r f; do
  n=$(basename "$f")
  case "$f" in
    */DemoRenders/shelf-*.mp4|*/DemoRenders/tile-*.mp4|*/DemoRenders/clip-*.mp4|*/DemoRenders/howto.mp4) git show "$FROM:$f" > "$S/v/$n" ;;
    */DemoRenders/carousel-*.jpg) git show "$FROM:$f" > "$S/j/$n" ;;
    */GlassIcons/*.jpg) git show "$FROM:$f" > "$S/glass/$n" ;;
    */Icon3D/*.png) git show "$FROM:$f" > "$S/i3d/$n" ;;
    */Onboarding/*.jpg) git show "$FROM:$f" > "$S/onb/$n" ;;
  esac
done
echo "Исходники — в $S"
