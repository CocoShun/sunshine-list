#!/usr/bin/env bash
# 把 install.sh + bin/ 打成一个自包含的单文件安装脚本：dist/sunshine-game-sync-install.sh
set -euo pipefail
cd "$(dirname "$0")"

OUT="${1:-dist/sunshine-game-sync-install.sh}"
mkdir -p "$(dirname "$OUT")"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cp install.sh "$tmp/install.sh"
if [ -f VERSION ]; then
    cp VERSION "$tmp/VERSION"
else
    printf 'dev\n' > "$tmp/VERSION"
fi
cp bin/sunshine-* "$tmp/bin/"
tar czf "$tmp/payload.tgz" -C "$tmp" install.sh VERSION bin

cat > "$OUT" <<'HEADER'
#!/usr/bin/env bash
# sunshine-game-sync 单文件安装脚本（自解压）
#   bash <本文件>              # 安装 / 升级
#   bash <本文件> --uninstall  # 卸载
set -euo pipefail
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
awk 'f{print} /^__PAYLOAD__$/{f=1}' "$0" | base64 -d | tar xz -C "$tmp"
bash "$tmp/install.sh" "$@"
exit $?
HEADER

printf '__PAYLOAD__\n' >> "$OUT"
base64 -w0 "$tmp/payload.tgz" >> "$OUT"
printf '\n' >> "$OUT"
chmod +x "$OUT"
echo "已生成 $OUT（$(du -h "$OUT" | cut -f1)）"
