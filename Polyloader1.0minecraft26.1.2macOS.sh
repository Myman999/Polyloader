#!/usr/bin/env bash
set -euo pipefail

MINECRAFT_VERSION="${1:-26.1.2}"
MINECRAFT_DIR="${MINECRAFT_DIR:-$HOME/Library/Application Support/minecraft}"
POLYLOADER_VERSION='1.0'
MAIN_CLASS='dev.polyloader.bootstrap.PolyloaderLauncher'
MANIFEST_URL='https://launchermeta.mojang.com/mc/game/version_manifest_v2.json'
LIBRARY_BASE_URL='https://libraries.minecraft.net'
TEMP_FILES=()

cleanup() {
    for file in "${TEMP_FILES[@]}"; do
        rm -f "$file"
    done
}
trap cleanup EXIT

case "$MINECRAFT_VERSION" in
    ''|*[!A-Za-z0-9._-]*)
        printf 'Invalid Minecraft version: %s\n' "$MINECRAFT_VERSION" >&2
        exit 2
        ;;
esac

if [ ! -d "$MINECRAFT_DIR" ]; then
    printf 'Minecraft directory not found: %s\n' "$MINECRAFT_DIR" >&2
    exit 1
fi

for command_name in curl python3 awk wc tr mktemp; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        printf 'Required command not found: %s\n' "$command_name" >&2
        exit 1
    fi
done

if command -v sha1sum >/dev/null 2>&1; then
    sha1_file() { sha1sum "$1" | awk '{ print $1 }'; }
elif command -v shasum >/dev/null 2>&1; then
    sha1_file() { shasum -a 1 "$1" | awk '{ print $1 }'; }
else
    printf 'Neither sha1sum nor shasum is available.\n' >&2
    exit 1
fi

if ! curl -fsSL --retry 2 "$MANIFEST_URL" |
    python3 -c 'import json, sys; version = sys.argv[1]; data = json.load(sys.stdin); sys.exit(0 if any(item.get("id") == version and item.get("type") == "release" for item in data.get("versions", [])) else 1)' "$MINECRAFT_VERSION"; then
    printf 'Minecraft release %s was not found in Mojang'\''s version manifest, or the manifest could not be fetched.\n' "$MINECRAFT_VERSION" >&2
    exit 1
fi

if [ "$MINECRAFT_VERSION" != '26.3' ]; then
    printf 'Warning: Polyloader 1.0 has only been verified with Minecraft 26.3; %s may not launch.\n' "$MINECRAFT_VERSION" >&2
fi

library_root="$MINECRAFT_DIR/libraries"
mkdir -p "$library_root"

file_size() {
    wc -c < "$1" | tr -d '[:space:]'
}

while IFS='|' read -r library_name relative_path expected_sha1 expected_size; do
    artifact_url="$LIBRARY_BASE_URL/$relative_path"
    destination="$library_root/$relative_path"

    if [ -f "$destination" ] &&
        [ "$(file_size "$destination")" -eq "$expected_size" ] &&
        [ "$(sha1_file "$destination")" = "$expected_sha1" ]; then
        continue
    fi

    mkdir -p "$(dirname "$destination")"
    temporary_file="$(mktemp "${destination}.download.XXXXXX")"
    TEMP_FILES+=("$temporary_file")
    curl -fsSL --retry 2 --output "$temporary_file" "$artifact_url"

    if [ "$(file_size "$temporary_file")" -ne "$expected_size" ]; then
        printf 'Downloaded artifact has an unexpected size: %s\n' "$artifact_url" >&2
        exit 1
    fi

    if [ "$(sha1_file "$temporary_file")" != "$expected_sha1" ]; then
        printf 'Downloaded artifact failed SHA-1 verification: %s\n' "$artifact_url" >&2
        exit 1
    fi

    mv -f "$temporary_file" "$destination"
done <<'LIBRARIES'
dev.polyloader:api:0.1.0|dev/polyloader/api/0.1.0/api-0.1.0.jar|af3539d5578a3a4d4094e1fb8db162c97c2c90cf|8981
org.ow2.asm:asm:9.8|org/ow2/asm/asm/9.8/asm-9.8.jar|dc19ecb3f7889b7860697215cae99c0f9b6f6b4b|126113
dev.polyloader:bootstrap:0.1.0|dev/polyloader/bootstrap/0.1.0/bootstrap-0.1.0.jar|ce5ac7ebd4f6e68ccdf1e1ee4a8eed4642fc5ca3|56071
dev.polyloader:core:0.1.0|dev/polyloader/core/0.1.0/core-0.1.0.jar|371e4b71e365d1dbc30bf6232f3bca743178909e|22149
com.google.errorprone:error_prone_annotations:2.48.0|com/google/errorprone/error_prone_annotations/2.48.0/error_prone_annotations-2.48.0.jar|bbe30942a31d1778c74cb272321267eca82dc708|20255
com.google.code.gson:gson:2.14.0|com/google/code/gson/gson/2.14.0/gson-2.14.0.jar|efc0e34ede4e3204eaefb84a00e55e8c86634382|313604
dev.polyloader:optimizer:0.1.0|dev/polyloader/optimizer/0.1.0/optimizer-0.1.0.jar|2f5efa48bb34e49ed94c6b29a763ccfb24932651|12142
LIBRARIES

profile_id="polyloader-$MINECRAFT_VERSION"
version_directory="$MINECRAFT_DIR/versions/$profile_id"
mkdir -p "$version_directory"
profile_path="$version_directory/$profile_id.json"
temporary_profile="$(mktemp "$profile_path.tmp.XXXXXX")"
TEMP_FILES+=("$temporary_profile")

PROFILE_ID="$profile_id" \
PROFILE_PATH="$profile_path" \
PROFILE_TEMP="$temporary_profile" \
MINECRAFT_VERSION="$MINECRAFT_VERSION" \
MAIN_CLASS="$MAIN_CLASS" \
python3 - <<'PY'
import json
import os

profile_id = os.environ["PROFILE_ID"]
profile_path = os.environ["PROFILE_PATH"]
profile_temp = os.environ["PROFILE_TEMP"]
version = os.environ["MINECRAFT_VERSION"]
main_class = os.environ["MAIN_CLASS"]

if os.path.exists(profile_path):
    with open(profile_path, encoding="utf-8") as existing_file:
        existing = json.load(existing_file)
    if existing.get("id") != profile_id or existing.get("mainClass") != main_class:
        raise SystemExit(f"Refusing to overwrite an unrelated profile file: {profile_path}")

artifacts = [
    ("dev.polyloader:api:0.1.0", "dev/polyloader/api/0.1.0/api-0.1.0.jar", "af3539d5578a3a4d4094e1fb8db162c97c2c90cf", 8981),
    ("org.ow2.asm:asm:9.8", "org/ow2/asm/asm/9.8/asm-9.8.jar", "dc19ecb3f7889b7860697215cae99c0f9b6f6b4b", 126113),
    ("dev.polyloader:bootstrap:0.1.0", "dev/polyloader/bootstrap/0.1.0/bootstrap-0.1.0.jar", "ce5ac7ebd4f6e68ccdf1e1ee4a8eed4642fc5ca3", 56071),
    ("dev.polyloader:core:0.1.0", "dev/polyloader/core/0.1.0/core-0.1.0.jar", "371e4b71e365d1dbc30bf6232f3bca743178909e", 22149),
    ("com.google.errorprone:error_prone_annotations:2.48.0", "com/google/errorprone/error_prone_annotations/2.48.0/error_prone_annotations-2.48.0.jar", "bbe30942a31d1778c74cb272321267eca82dc708", 20255),
    ("com.google.code.gson:gson:2.14.0", "com/google/code/gson/gson/2.14.0/gson-2.14.0.jar", "efc0e34ede4e3204eaefb84a00e55e8c86634382", 313604),
    ("dev.polyloader:optimizer:0.1.0", "dev/polyloader/optimizer/0.1.0/optimizer-0.1.0.jar", "2f5efa48bb34e49ed94c6b29a763ccfb24932651", 12142),
]

libraries = []
for name, path, sha1, size in artifacts:
    libraries.append({
        "name": name,
        "downloads": {
            "artifact": {
                "path": path,
                "sha1": sha1,
                "size": size,
                "url": f"https://libraries.minecraft.net/{path}",
            }
        },
    })

profile = {
    "id": profile_id,
    "inheritsFrom": version,
    "type": "release",
    "mainClass": main_class,
    "libraries": libraries,
}

with open(profile_temp, "w", encoding="utf-8") as profile_file:
    json.dump(profile, profile_file, indent=2)
    profile_file.write("\n")
PY

mv -f "$temporary_profile" "$profile_path"
printf 'Installed Polyloader %s for Minecraft %s.\n' "$POLYLOADER_VERSION" "$MINECRAFT_VERSION"
printf 'Open Minecraft Launcher, select Installations, and launch the Polyloader profile.\n'
