%% The native functions of holders.erl, in holders_nif.c.
-module(holders_nif).
-export([load/1, hold/3, pass_on/3, often/3]).

load(Dir) -> erlang:load_nif(filename:join(Dir, "holders_nif"), 0).

hold(_Term, _Told, _Milliseconds) -> erlang:nif_error(not_loaded).
pass_on(_Term, _To, _Milliseconds) -> erlang:nif_error(not_loaded).
often(_Term, _Told, _Times) -> erlang:nif_error(not_loaded).
