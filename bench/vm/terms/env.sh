# Source this. `otp 28|29|/path/to/bin` chooses the release: OTPBIN, LIB, REL, VSN, and PA with the libraries a VM needs.
# OTP28 and OTP29 name the bin directories; they default to the installations of mise.
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-${TMPDIR:-/tmp}/vm-terms}
# compile_compare.py times compile.sh, including this file. Use only shell
# builtins for its guard and keep its single-value stdout protocol intact.
case ${0##*/} in
  compile.sh)
    label=${BLEAM_EXPERIMENT-${BLOOM_EXPERIMENT-}}
    case $label in
      '') [ "${BLEAM_JIT-${BLOOM_JIT-off}}" = off ] || {
            echo 'Set BLEAM_JIT to off or supply BLEAM_EXPERIMENT.' >&2
            exit 1
          };;
      [!a-zA-Z0-9]*|*[!a-zA-Z0-9._-]*) echo 'Invalid BLEAM_EXPERIMENT label.' >&2; exit 1;;
      *) printf '# EXPERIMENT %s\n' "$label" >&2;;
    esac;;
  pairs.sh) "$HERE/../../../scripts/gate.py" --mixed || exit 1;;
  *) "$HERE/../../../scripts/gate.py" || exit 1;;
esac
otp() {
  case $1 in
    28) OTPBIN=${OTP28:-$HOME/.local/share/mise/installs/erlang/28.5/bin};;
    29) OTPBIN=${OTP29:-$HOME/.local/share/mise/installs/erlang/29.1.2/bin};;
    *) OTPBIN=$1;;
  esac
  LIB=$($OTPBIN/erl -noshell -eval 'io:put_chars(code:lib_dir()), halt().')
  REL=$($OTPBIN/erl -noshell -eval 'io:put_chars(erlang:system_info(otp_release)), halt().')
  VSN=$($OTPBIN/erl -noshell -eval 'io:put_chars(erlang:system_info(version)), halt().')
  PA=""; for n in erts stdlib kernel; do for p in $LIB/$n-*/ebin; do PA="$PA -pa $p"; done; done
  BEAMS=$WORK/beams-$REL; mkdir -p $BEAMS
  # Compiled elsewhere and then moved, because several of these may start at once.
  for m in tm_bench tm_fuzz; do
    [ $BEAMS/$m.beam -nt $HERE/$m.erl ] || { new=$(mktemp -d $WORK/new.XXXXXX) && $OTPBIN/erlc -o $new $HERE/$m.erl && mv $new/$m.beam $BEAMS && rmdir $new; } || exit 2
  done
}
