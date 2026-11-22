#!/bin/zsh
# DOSPGA release bitstream: the production configuration of gowin/nano20k/run.sh.
#   gowin/nano20k/release.sh          build only (gowin/nano20k/build/impl/pnr/nano20k.fs)
#   gowin/nano20k/release.sh load     build, then load into FPGA SRAM (lost on power-off)
# USB keyboard/mouse/storage through a full-speed hub, single-port cache at
# 40.5 MHz, I2S audio with Sound Blaster DMA, no diagnostic overlays.
export USB_PROBE=1 USB_STORAGE=1 USB_HUB_ONLY=1 CACHE_SP=1 NOHUD=1 MINIMAL=1 \
	VIDEO_PATTERN=0 AUDIO_TONE=0 AUDIO_PCM=1 SB_DIRECT=0 SB_DMA=1 \
	SHADOW=0 WBRAW=0 WBPATH=0 WBCHECK=0 ADDRMIX=0 ALTERNATE=0 DIAG37125=0
exec zsh ${0:A:h}/run.sh "$@"
