#!/system/bin/sh
MODDIR=${0%/*}

until [ "$(getprop sys.boot_completed)" = 1 ]; do
	sleep 2
done
sleep 15

. "$MODDIR/common/compat.sh"
. "$MODDIR/common/apply.sh"

# only reached when passthrough is active
. "$MODDIR/common/position.sh"
. "$MODDIR/common/matenc.sh"
. "$MODDIR/common/quietlog.sh"
matenc_watch &
quietlog_watch &
position_watch
