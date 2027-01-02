# Dolby bug: TrueHD skips (log: "mat_encoder_process error 106") where a film's audio timing has a
# gap, e.g. Moana 2 at 57 s, and often after a resume or seek. Dolby's MAT encoder wraps TrueHD for
# HDMI and pads gaps so the audio stays on time. Two things are wrong with that:
#   1. Its output limit is 61408 bytes but a whole MAT frame needs 61424, so a gap longer than about
#      one frame (20 ms) fails. The memory behind it is 61440 bytes. -> limit 61424
#   2. When the new position needs less lead time than the old one, the padding is negative, wraps to
#      about 4 MB and fails. -> negative padding counts as none
# The HAL then drops audio and rebuilds the encoder, which is the skip. The HAL runs the library from
# /dev/audio_utils, not from the file in /odm, so the fix goes into its memory.
# Addresses go past 2^31: this needs busybox ash (Magisk runs service.sh in it), not /system/bin/sh.
MAT_LIB=/odm/lib/ms12/libdolbyms12.so
MAT_LIB_CODE=4259840 # hash only the code: a 32-byte block after it is different on every boot
MAT_LIB_SHA256=e38288a3283a837ccd73eefadcdd41fe84cfa9e422bbc9b00dfbec9359680190 # same on CA and US
MAT_HAL=android.hardware.audio.service-droidlogic
MAT_LIMIT=$((0x280620)) # movw r1, #61408 -> #61424
MAT_LIMIT_STOCK=e01f0ee3
MAT_LIMIT_FIXED=f01f0ee3
MAT_PAD=$((0x281c14)) # pad = (in * bytes - pos) & mask -> the same, but 0 if the top bit is set
MAT_PAD_STOCK=b400d5e100c0e0e3be13d5e1003095e5242095e591000ee001188ce00000a0e30c0085e503004ee018308de2010000e0
MAT_PAD_FIXED=0c0085e5b4e0d5e1be13d5e1003095e5242095e5910e0ee003004ee0810710e1001061e20108c0e10000a01318308de2
MAT_DD="/system/bin/toybox dd" # busybox dd cannot seek in /proc/pid/mem here

mat_read() { $MAT_DD if=/proc/$1/mem iflag=skip_bytes skip=$2 bs=$3 count=1 2>/dev/null | xxd -p | tr -d ' \n'; }
mat_write() { echo "$3" | xxd -r -p | $MAT_DD of=/proc/$1/mem oflag=seek_bytes seek=$2 bs=48 count=1 conv=notrunc 2>/dev/null; }

matenc_fix() { # $1 = the HAL's pid
	local base now
	base=$(grep -m 1 'r-xp 00000000 .*/dev/audio_utils' /proc/$1/maps 2>/dev/null | cut -d- -f1)
	[ -n "$base" ] || return 2
	base=$((0x$base))
	now="$(mat_read $1 $((base + MAT_LIMIT)) 4) $(mat_read $1 $((base + MAT_PAD)) 48)"
	case "$now" in
	"$MAT_LIMIT_FIXED $MAT_PAD_FIXED") return 0 ;;
	"$MAT_LIMIT_STOCK $MAT_PAD_STOCK") ;;
	*) return 1 ;;
	esac
	mat_write $1 $((base + MAT_PAD)) $MAT_PAD_FIXED
	mat_write $1 $((base + MAT_LIMIT)) $MAT_LIMIT_FIXED
	now="$(mat_read $1 $((base + MAT_LIMIT)) 4) $(mat_read $1 $((base + MAT_PAD)) 48)"
	[ "$now" = "$MAT_LIMIT_FIXED $MAT_PAD_FIXED" ] && return 0
	mat_write $1 $((base + MAT_PAD)) $MAT_PAD_STOCK
	mat_write $1 $((base + MAT_LIMIT)) $MAT_LIMIT_STOCK
	return 1
}

# the HAL starts without the fix every time, so look for a new one now and then
matenc_watch() {
	local pid last= odd=
	if [ "$(head -c $MAT_LIB_CODE $MAT_LIB 2>/dev/null | sha256sum | cut -d' ' -f1)" != $MAT_LIB_SHA256 ]; then
		log "TrueHD skip fix: not this build of libdolbyms12.so, skipped"
		return
	fi
	while :; do
		pid=$(pidof $MAT_HAL)
		if [ -n "$pid" ] && [ "$pid" != "$last" ]; then
			if matenc_fix "$pid"; then
				last=$pid
				log "TrueHD skip fix: on (audio HAL $pid)"
			elif [ "$odd" != "$pid" ]; then
				odd=$pid
				log "TrueHD skip fix: could not be applied (audio HAL $pid)"
			fi
		fi
		sleep 15
	done
}
