# Two audio HAL warnings fill the log during normal passthrough and push out useful messages:
#   - TrueHD "parse fail or not enough data! ret = -1" (about 24 a second): the parser kept a partial
#     frame for the next write. Real parser errors are ret = -2 and are still logged.
#   - DTS "Warning, Invalid input buffer!" (about 280 a second): the mixer was given 0 bytes, so there
#     was nothing to mix. A missing buffer with a size is still logged.
# Only the log call is skipped, in the audio HAL's memory; results are the same. All other messages
# stay, "mat_encoder_process error" included. Needs busybox ash, like matenc.sh.
QL_HAL=android.hardware.audio.service-droidlogic
QL_DD="/system/bin/toybox dd" # busybox dd cannot seek in /proc/pid/mem here

# ble -> blt after "cmp r0, #-1": -1 takes the normal path, which ends the same way without the log
QL_THD_LIB=/vendor/lib/hw/audio.primary.amlogic.so
QL_THD_AT="0xb133c 0xb1334" # file offset on CA, US
QL_THD_STOCK=b0f1ff3f40f3ac80d4f8740588b10d98
QL_THD_FIXED=b0f1ff3fc0f2ac80d4f8740588b10d98

# same two stores in less space, plus "skip the log if the size is 0"
QL_MIX_LIB=/vendor/lib/libamaudioutils.so
QL_MIX_AT="0x15dae" # same library on CA and US
QL_MIX_STOCK=25607068606005203349334a79447a44
QL_MIX_FIXED=7768a0c437b105203349334a79447a44

ql_read() { $QL_DD if=/proc/$1/mem iflag=skip_bytes skip=$2 bs=16 count=1 2>/dev/null | xxd -p | tr -d ' \n'; }
ql_write() { echo "$3" | xxd -r -p | $QL_DD of=/proc/$1/mem oflag=seek_bytes seek=$2 bs=16 count=1 conv=notrunc 2>/dev/null; }

ql_patch() { # pid library "file offsets" stock fixed
	local start off at addr
	set -- "$@" $(grep -m 1 " r-xp .* $2\$" /proc/$1/maps 2>/dev/null | sed 's/-[^ ]* r-xp / /' | cut -d' ' -f1,2)
	[ -n "$7" ] || return 1
	start=$((0x$6))
	off=$((0x$7))
	for at in $3; do
		addr=$((start + at - off))
		case "$(ql_read $1 $addr)" in
		"$5") return 0 ;;
		"$4")
			ql_write $1 $addr $5
			[ "$(ql_read $1 $addr)" = "$5" ] && return 0
			ql_write $1 $addr $4
			return 1
			;;
		esac
	done
	return 1
}

# the HAL starts unpatched every time, so look for a new one now and then
quietlog_watch() {
	local pid last= thd mix
	while :; do
		pid=$(pidof $QL_HAL)
		if [ -n "$pid" ] && [ "$pid" != "$last" ]; then
			last=$pid
			thd=skipped mix=skipped
			ql_patch $pid $QL_THD_LIB "$QL_THD_AT" $QL_THD_STOCK $QL_THD_FIXED && thd=on
			ql_patch $pid $QL_MIX_LIB "$QL_MIX_AT" $QL_MIX_STOCK $QL_MIX_FIXED && mix=on
			log "quieter log: TrueHD $thd, DTS $mix (audio HAL $pid)"
		fi
		sleep 15
	done
}
