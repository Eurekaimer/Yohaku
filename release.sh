#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
case ${1:-arm64} in
  arm64|arm32|universal|aab) targets=("${1:-arm64}") ;;
  all) targets=(arm64 universal aab) ;;
  *) die 'Usage: ./release.sh [arm64|arm32|universal|aab|all]' ;;
esac

release=$(awk '/^version:/ {print $2}' pubspec.yaml)
[[ $release =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]] || die 'Expected version: x.y.z+build in pubspec.yaml'
VERSION=${BASH_REMATCH[1]}
BUILD=${BASH_REMATCH[2]}
info=lib/app/app_info.dart
if ! grep -Fxq "  static const String version = '$VERSION';" "$info" ||
   ! grep -Fxq "  static const int buildNumber = $BUILD;" "$info"; then
  die "Update YohakuAppInfo to match pubspec.yaml ($release)"
fi

configure_proxy() {
  local protocol=$1 proxy=$2 host port
  [[ -n $proxy ]] || return 0
  [[ $proxy =~ ^(https?://)?([^/@]+@)?([a-zA-Z0-9._-]+|\[[0-9a-fA-F:]+\])(:([0-9]+))?/?$ ]] ||
    die "Invalid ${protocol}_proxy URL"
  host=${BASH_REMATCH[3]}
  port=${BASH_REMATCH[5]:-80}
  if [[ $proxy == https://* && -z ${BASH_REMATCH[5]:-} ]]; then port=443; fi
  export GRADLE_OPTS="${GRADLE_OPTS:-} -D$protocol.proxyHost=$host -D$protocol.proxyPort=$port"
}
configure_proxy http "${http_proxy:-}"
configure_proxy https "${https_proxy:-${http_proxy:-}}"

if [[ ${targets[0]} != aab ]]; then
  aapt2=$(command -v aapt2 || true)
  if [[ -z $aapt2 ]]; then
    sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
    if [[ -z $sdk && -f android/local.properties ]]; then
      sdk=$(sed -n 's/^sdk.dir=//p' android/local.properties)
    fi
    aapt2=$(printf '%s\n' "${sdk:-$HOME/Android/Sdk}"/build-tools/*/aapt2 | sort -V | tail -1)
  fi
  [[ -x $aapt2 ]] || die 'Install Android SDK build-tools or put aapt2 on PATH'
fi

mkdir -p dist
prefix="yohaku-v$VERSION-android"
rows=()
for target in "${targets[@]}"; do
  case $target in
    arm64) platform=android-arm64; abi=arm64-v8a ;;
    arm32) platform=android-arm; abi=armeabi-v7a ;;
    universal) platform=android-arm,android-arm64,android-x64; abi=universal ;;
    aab) abi=bundle ;;
  esac
  if [[ $target == aab ]]; then
    flutter build appbundle --release
    source_file=build/app/outputs/bundle/release/app-release.aab
    file="$prefix-release.aab"
  else
    ORG_GRADLE_PROJECT_yohakuCompressNativeLibs=true \
      flutter build apk --release --target-platform "$platform"
    source_file=build/app/outputs/flutter-apk/app-release.apk
    file="$prefix-$abi-release.apk"
    permissions=$("$aapt2" dump permissions "$source_file")
    if [[ $permissions =~ android\.permission\.(INTERNET|VIBRATE) ]]; then
      die "$file declares ${BASH_REMATCH[0]}"
    fi
  fi
  cp -- "$source_file" "dist/$file"
  (cd dist && sha256sum "$file" > "$file.sha256")
  read -r digest _ < "dist/$file.sha256"
  rows+=("dist/$file" "$abi" "$release" "$(wc -c < "dist/$file")" "$digest")
done
printf '\n'
printf '%-54s %-12s %-14s %12s  %s\n' File ABI Version Bytes SHA-256 "${rows[@]}"
