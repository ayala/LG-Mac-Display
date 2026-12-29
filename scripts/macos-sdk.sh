# Swift Build can omit the SDK root from the final Clang invocation, causing
# ld to record the deployment target as the SDK and AppKit to use legacy UI.
# Pass the selected SDK to the linker driver without changing the minimum OS.
sdk_path="$(xcrun --show-sdk-path)"
sdk_args=(--sdk "$sdk_path" -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk_path")

verify_macos_sdk() {
    local version
    version="$(otool -arch all -l "$1" | awk '$1 == "sdk" && (!min || $2+0 < min) { min=$2 } END {print min}')"
    if [[ -z "$version" || "${version%%.*}" -lt 26 ]]; then
        echo "Expected an app linked with macOS SDK 26 or newer, found ${version:-unknown}." >&2
        return 1
    fi
    echo "Linked macOS SDK $version"
}
