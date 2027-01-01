"""Prepare a private stock OTP for vm/check.sh. Never called by Bleam or its packager."""
import os, shutil, subprocess, sys
from pathlib import Path

# Ask the trusted stock process about its own compiled config.h, before any comparisons.
# Driver registration depends on the library at runtime and is not a build setting.
QUERY = r'''
Info = try erlang:system_info(compile_info) catch error:badarg -> [] end,
Header = case proplists:get_all_values(config_h, Info) of [H] -> H; _ -> "" end,
Lines = binary:split(iolist_to_binary(Header), <<"\n">>, [global]),
Find = fun(K) -> [L || L <- Lines, binary:match(L, K) =/= nomatch] end,
Decision = case {Find(<<"HAVE_LIBSCTP">>), Find(<<"HAVE_SCTP_H">>)} of
    {[<<"/* #undef HAVE_LIBSCTP */">>], [<<"#define HAVE_SCTP_H 1">>]} -> enabled;
    {[<<"/* #undef HAVE_LIBSCTP */">>], [<<"/* #undef HAVE_SCTP_H */">>]} -> disabled;
    _ -> unknown
end,
{ok, [[Bin]]} = init:get_argument(bindir),
{ok, Exe} = file:read_link("/proc/self/exe"),
io:format("~nstock~n~ts~n~ts~n~ts~n~s~n~s~n~s~n", [code:root_dir(), Bin, Exe,
    erlang:system_info(otp_release), erlang:system_info(version), Decision]), halt().
'''


def stock(erl):
    data = subprocess.check_output([erl, "-noshell", "-eval", QUERY])
    root, bindir, exe, release, version, decision = data.decode().rsplit("\nstock\n", 1)[1].splitlines()
    root = Path(root)
    programs = root / ("erts-" + version) / "bin"
    if not programs.samefile(bindir) or not (programs / "beam.smp").samefile(exe):
        sys.exit("stock OTP emulator and installation do not match")
    return root, programs, release, decision


def prepare(dest):
    if os.path.lexists(dest):
        sys.exit(f"refusing to reuse {dest}")
    root, programs, release, decision = stock("erl")
    configured, driver = "sctp_configured", "sctp_inet"
    markers = {name for name in (configured, driver) if os.path.lexists(programs / name)}
    for name in markers:
        path = programs / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size:
            sys.exit(f"invalid SCTP marker {path}")
    enabled = decision == "enabled"
    if release in os.environ.get("SCTP_OTP", "").split() and not enabled:
        sys.exit(f"SCTP_OTP conflicts with or cannot be verified against {root}")
    if decision == "unknown" or release not in ("28", "29"):
        return
    if markers and (driver in markers) != enabled:
        sys.exit(f"SCTP markers disagree with stock OTP at {root}")
    if configured in markers:
        return

    # All consumers discover the same root, including direct -bindir launches and
    # scripts/otp.sh. Only stock uses the original emulator. Copy relocatable launchers.
    dest.mkdir()
    for directory in (root, root / "bin", programs.parent, programs):
        target = dest / directory.relative_to(root)
        for src in directory.iterdir():
            path = target / src.name
            if src in (root / "bin", programs.parent, programs):
                path.mkdir()
            elif directory == programs and src.name in (configured, driver):
                continue
            elif directory.name == "bin" and src.name in ("erl", "erlc", "dyn_erl"):
                shutil.copy2(src, path)
            else:
                path.symlink_to(src)
    here = dest / programs.relative_to(root)
    (here / configured).touch()
    if enabled:
        (here / driver).touch()
    if stock(dest / "bin/erl") != (dest, here, release, decision):
        sys.exit("private stock OTP did not preserve the selected build")


if __name__ == "__main__":
    prepare(Path(sys.argv[1]).absolute())
