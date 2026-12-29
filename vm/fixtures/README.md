# Module reload fixtures

Use OTP 28.5 (compiler 9.0.6). Run erlc in a scratch copy of this directory.
For each BEAM, run `python3 embed.py NAME.beam` and rename the resulting
`reload_bytes` function as indicated. Outputs belong in the parent vm directory.

- reload_fixture.blood uses `erlc +deterministic -DVERSION=b reload_candidate.erl` with no rename.
- reload_many.blood uses `erlc +deterministic reload_many.erl` and `reload_many_bytes`.
- undefined.blood uses `erlc +deterministic undefined.erl` and `undefined_bytes`.
- retry_apply.blood uses `erlc +deterministic -DREV=old retry_apply.erl`, then
  the same command with `-DREV=new`. Embed each before overwriting the BEAM.
  Join `retry_old` and `retry_new` with a blank line under one namespace declaration.

The isolate probe uses OTP 29.1.2. Run `erlc +deterministic isolate_probe.erl`
and embed with the same script, renaming the function to `isolate_probe_bytes`
in `vm/isolate_fixture.blood`.
