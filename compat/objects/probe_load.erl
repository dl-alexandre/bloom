-module(probe_load).
-export([missing/0, bad/0, reject/0, good/0, ping/0]).
missing() -> erlang:load_nif("./missing", 0).
bad() -> erlang:load_nif("./bad", 0).
reject() -> erlang:load_nif("./good", 1).
good() -> erlang:load_nif("./good", 0).
ping() -> stub.
