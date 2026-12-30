# Android bug: AudioFlinger returns the bytes written to a raw (TrueHD / DTS-HD) output as a signed
# 32-bit number (AudioFlingerServerAdapter::getRenderPosition). At 2 GiB, 48 to 70 minutes into a
# film, the call starts to fail, apps are told the playback position is 0, and the player freezes or
# stops. Two instructions in audioserver's copy of libaudioclient.so are changed, in memory, so that
# the number stops at its maximum instead. The playback position next to it is not touched, and
# AudioTrack does not use the byte count.
POS_LIB=/system/lib/libaudioclient.so
POS_LIB_SHA256=4f859ed65dbb6f8ef0b1129ca27f5940fa9527328cfefea573511d60d5ddbd28 # same on CA and US
POS_CTX=$((0x89292)) # 16 bytes from here, before and after
POS_STOCK=014648bf6ff01501b0f1ff3fe7dd0198
POS_FIXED=014648bf6ff00041b0f1ff3f00bf0198
POS_DD="/system/bin/toybox dd" # busybox dd cannot seek in /proc/pid/mem here

pos_read() { $POS_DD if=/proc/$1/mem iflag=skip_bytes skip=$(($2 + POS_CTX)) bs=16 count=1 2>/dev/null | xxd -p; }
pos_write() { echo "$3" | xxd -r -p | $POS_DD of=/proc/$1/mem oflag=seek_bytes seek=$2 bs=2 count=1 conv=notrunc 2>/dev/null; }

position_fix() { # $1 = audioserver's pid
	local start base
	start=$(grep " r-xp 00031000 .*$POS_LIB" /proc/$1/maps 2>/dev/null | cut -d- -f1)
	[ -n "$start" ] || return 2
	base=$((0x$start - 0x31000))
	case "$(pos_read $1 $base)" in
	"$POS_FIXED") return 0 ;;
	"$POS_STOCK") ;;
	*) return 1 ;;
	esac
	pos_write $1 $((base + 0x89298)) 0041 # negative count -> 2147483647 (was: error code)
	pos_write $1 $((base + 0x8929e)) 00bf # and do not take the error exit
	[ "$(pos_read $1 $base)" = "$POS_FIXED" ]
}

# audioserver starts without the fix every time, so look for a new one now and then
position_watch() {
	local pid last= odd=
	if [ "$(sha256sum $POS_LIB | cut -d' ' -f1)" != $POS_LIB_SHA256 ]; then
		log "2 GiB position fix: not this build of libaudioclient.so, skipped"
		return
	fi
	while :; do
		pid=$(pidof audioserver)
		if [ -n "$pid" ] && [ "$pid" != "$last" ]; then
			if position_fix "$pid"; then
				last=$pid
				log "2 GiB position fix: on (audioserver $pid)"
			elif [ "$odd" != "$pid" ]; then
				odd=$pid
				log "2 GiB position fix: could not be applied (audioserver $pid)"
			fi
		fi
		sleep 15
	done
}
