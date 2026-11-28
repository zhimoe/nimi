#!/bin/sh
# Cross-compile Windows smoke tests with Nim and Zig; does not run them.
set -eu
cd "$(dirname "$0")/.."
command -v zig >/dev/null
case "${1:-amd64}" in
  amd64) cpu=amd64; target=x86_64-windows-gnu; loader=x64; output=dist/windows-tests ;;
  arm64) cpu=arm64; target=aarch64-windows-gnu; loader=arm64; output=dist/windows-tests-arm64 ;;
  *) echo "usage: $0 [amd64|arm64]" >&2; exit 2 ;;
esac
compiler_dir=$(mktemp -d)
trap 'rm -rf "$compiler_dir"' EXIT HUP INT TERM
cat > "$compiler_dir/cc" <<WRAPPER
#!/bin/sh
exec zig cc -target "$target" "\$@"
WRAPPER
chmod +x "$compiler_dir/cc"
mkdir -p "$output"
cp "src/nimi/platform/windows/webview2/sdk/$loader/WebView2Loader.dll" "$output/"
tests=$("${NIM:-nim}" r --hints:off scripts/run_tests.nim --list --target:windows)
for test_path in $tests; do
  test_name=$(basename "$test_path" .nim)
  "${NIM:-nim}" c --os:windows --cpu:"$cpu" --cc:clang \
    --clang.exe:"$compiler_dir/cc" --clang.linkerexe:"$compiler_dir/cc" \
    --nimcache:"$output/nimcache/$test_name" --hints:off \
    -o:"$output/$test_name.exe" "$test_path"
done
"${NIM:-nim}" c --os:windows --cpu:"$cpu" --cc:clang --passL:-Wl,--subsystem,windows \
  --clang.exe:"$compiler_dir/cc" --clang.linkerexe:"$compiler_dir/cc" \
  --nimcache:"$output/nimcache/environment" --hints:off \
  -o:"$output/NimiEnvironment.exe" examples/environment/main.nim
"${NIM:-nim}" c --os:windows --cpu:"$cpu" --cc:clang \
  --clang.exe:"$compiler_dir/cc" --clang.linkerexe:"$compiler_dir/cc" \
  --nimcache:"$output/nimcache/nimi" --hints:off -o:"$output/nimi.exe" src/nimi/cli.nim
