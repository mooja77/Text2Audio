#!/usr/bin/env bash
set -euo pipefail

source_dir=$(cygpath -u "$1")
jobs=$2

# Windows fast voices use AAC/M4B, PCM WAV, float PCM pipes, JPEG and WebP.
# The app converts PNG with Windows imaging so FFmpeg does not need zlib.
# Chapter MP3 export uses Windows Media Foundation. Its upstream encoder
# shares a source file with video encoders and needs the D3D11 types.
# Keep MinGW's optional POSIX time wrappers out of time.h. FFmpeg uses
# the Windows clock and sleep APIs and does not need winpthreads.
bash "$source_dir/configure" \
    --arch=x86_64 --target-os=mingw32 --cc=gcc --cxx=g++ --extra-ldflags=-static-libgcc --extra-cflags=-DIN_WINPTHREAD \
    --disable-all --disable-autodetect --disable-network --disable-doc --disable-debug \
    --enable-ffmpeg --enable-ffprobe --enable-avcodec --enable-avfilter --enable-avformat \
    --enable-swscale --enable-swresample --enable-mediafoundation --enable-d3d11va \
    --enable-protocol=file,pipe \
    --enable-demuxer=concat,ffmetadata,image2,image_jpeg_pipe,image_webp_pipe,mov,wav,pcm_f32le,mp3 \
    --enable-muxer=image2,ipod,mov,null,wav,pcm_f32le,mp3 \
    --enable-decoder=aac,mjpeg,webp,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,mp3 \
    --enable-encoder=aac,mjpeg,pcm_s16le,pcm_f32le,mp3_mf \
    --enable-filter=anull,null,aresample,aformat,format,scale,highpass,loudnorm,atempo,volumedetect

make -j"$jobs" ffmpeg.exe ffprobe.exe
