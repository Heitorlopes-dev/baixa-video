#!/usr/bin/env bash
# Baixa yt-dlp, ffmpeg, ffprobe e deno para src-tauri/binaries com o sufixo do
# alvo, que é o nome que o Tauri exige para externalBin. Com o alvo
# aarch64-linux-android, baixa só o QuickJS-NG para o APK (veja abaixo).
# Versões fixas e SHA-256 conferido: duas builds da mesma tag saem iguais.
# Para atualizar: troque a versão, rode uma vez com CHECK=0, copie os hashes
# que o script imprime para a tabela abaixo e confira a origem.
# Uso: scripts/fetch-sidecars.sh [alvo]   (padrão: o host do rustc)
set -euo pipefail

YTDLP_VERSION="2026.12.12"
# Use sempre a última build do mês: as diárias saem do ar em umas duas semanas (404 no
# build), as de fim de mês ficam guardadas.
FFMPEG_TAG="autobuild-2026-11-29-21-54"
FFMPEG_BUILD="N-129398-gbfce5ca571"
DENO_VERSION="v2.9.7"

QUICKJS_NG_VERSION="v0.17.0"
SHA_QUICKJS_NG_AARCH64="3372133484edf50a69f3c67903af41206d22a061e930e3cfb63269272ef56d2e"

TARGET="${1:-$(rustc -vV | sed -n 's/^host: //p')}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Android: Python, yt-dlp e ffmpeg vêm da youtubedl-android (Gradle). Daqui sai só o
# QuickJS-NG, cerca de 2x mais rápido que o QuickJS da biblioteca no desafio do YouTube.
# Vai para jniLibs com nome lib*.so: é o único jeito de o Android deixar executar.
if [ "$TARGET" = "aarch64-linux-android" ]; then
	JNI="$ROOT/src-tauri/gen/android/app/src/main/jniLibs/arm64-v8a"
	mkdir -p "$JNI"
	echo "QuickJS-NG $QUICKJS_NG_VERSION ($TARGET)"
	curl -fsSL -o "$JNI/libqjsng.so" "https://github.com/quickjs-ng/quickjs/releases/download/$QUICKJS_NG_VERSION/qjs-linux-aarch64"
	actual="$(sha256sum "$JNI/libqjsng.so" | cut -d' ' -f1)"
	echo "  sha256 libqjsng.so = $actual"
	if [ "${CHECK:-1}" = "1" ] && [ "$actual" != "$SHA_QUICKJS_NG_AARCH64" ]; then
		echo "HASH DIFERENTE em libqjsng.so (esperado $SHA_QUICKJS_NG_AARCH64)" >&2; exit 1
	fi
	chmod +x "$JNI/libqjsng.so"
	ls -la "$JNI"
	exit 0
fi

DIR="$ROOT/src-tauri/binaries"
mkdir -p "$DIR"

case "$TARGET" in
	x86_64-pc-windows-msvc)
		EXT=".exe"; YTDLP="yt-dlp.exe"; FF="ffmpeg-$FFMPEG_BUILD-win64-gpl"; FF_ARCHIVE="zip"
		SHA_YTDLP="4ecf269cf8d492df9a1e5c8b52658a2b531bb18cb7739045229707fa3d8c76b6"
		SHA_FFMPEG="55277e216975a31c094a5c6359ff4908cb065f8f799ae67e4caadca2b45e29f5"
		SHA_FFPROBE="f646e957338a8e6c32199160ed7f478a747b72d6269f974c11cbadfb93ee8cf8"
		SHA_DENO="e020f3e232bd16e33768dee528e5983349c962952051ced0a5d58ad42f5d9b33" ;;
	x86_64-unknown-linux-gnu)
		EXT=""; YTDLP="yt-dlp_linux"; FF="ffmpeg-$FFMPEG_BUILD-linux64-gpl"; FF_ARCHIVE="tar.xz"
		SHA_YTDLP="57fb976d662123be366065e364f0f4a8924007c2988c7b1ca3b309201333cc7a"
		SHA_FFMPEG="cc2d0e0ccec2265ac5dd4f1e577e6e177fb05f416de870fe2d798cabde3d1e7c"
		SHA_FFPROBE="0f009f357ca9522d2c8cd70cc61cf61c199d2d34775f9172918745d90a33db72"
		SHA_DENO="ce6a052beb97c2b92de67077e3f3924ba7c9661ede0d8dc2f66a116a3c841f21" ;;
	*)
		echo "alvo sem suporte: $TARGET" >&2; exit 1 ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Extrai só os membros pedidos de um zip (python porque o tar do Linux não abre zip).
unzip_members() { # unzip_members <zip> <destino> <membro>...
	python3 - "$@" <<'PY'
import sys, zipfile
archive, dest, *members = sys.argv[1:]
with zipfile.ZipFile(archive) as z:
    for m in members:
        z.extract(m, dest)
PY
}

check() { # check <arquivo> <sha256 esperado>
	local actual
	actual="$(sha256sum "$1" | cut -d' ' -f1)"
	echo "  sha256 $(basename "$1") = $actual"
	if [ "${CHECK:-1}" = "1" ] && [ "$actual" != "$2" ]; then
		echo "HASH DIFERENTE em $1 (esperado $2)" >&2; exit 1
	fi
}

echo "yt-dlp $YTDLP_VERSION ($TARGET)"
curl -fsSL -o "$DIR/yt-dlp-$TARGET$EXT" "https://github.com/yt-dlp/yt-dlp/releases/download/$YTDLP_VERSION/$YTDLP"
check "$DIR/yt-dlp-$TARGET$EXT" "$SHA_YTDLP"

echo "ffmpeg + ffprobe $FFMPEG_BUILD ($TARGET)"
curl -fsSL -o "$TMP/ff.$FF_ARCHIVE" "https://github.com/yt-dlp/FFmpeg-Builds/releases/download/$FFMPEG_TAG/$FF.$FF_ARCHIVE"
if [ "$FF_ARCHIVE" = "zip" ]; then
	unzip_members "$TMP/ff.zip" "$TMP" "$FF/bin/ffmpeg$EXT" "$FF/bin/ffprobe$EXT"
else
	tar -xf "$TMP/ff.$FF_ARCHIVE" -C "$TMP" "$FF/bin/ffmpeg$EXT" "$FF/bin/ffprobe$EXT"
fi
mv "$TMP/$FF/bin/ffmpeg$EXT" "$DIR/ffmpeg-$TARGET$EXT"
mv "$TMP/$FF/bin/ffprobe$EXT" "$DIR/ffprobe-$TARGET$EXT"
check "$DIR/ffmpeg-$TARGET$EXT" "$SHA_FFMPEG"
check "$DIR/ffprobe-$TARGET$EXT" "$SHA_FFPROBE"

echo "deno $DENO_VERSION ($TARGET)"
curl -fsSL -o "$TMP/deno.zip" "https://github.com/denoland/deno/releases/download/$DENO_VERSION/deno-$TARGET.zip"
unzip_members "$TMP/deno.zip" "$TMP" "deno$EXT"
mv "$TMP/deno$EXT" "$DIR/deno-$TARGET$EXT"
check "$DIR/deno-$TARGET$EXT" "$SHA_DENO"

chmod +x "$DIR"/*
ls -la "$DIR"
