%% Compile twice with -DVERSION=1 and -DVERSION=2.
-module(saved_target).
-export([save/0, pin/1]).

save() -> fun() -> ?VERSION end.

pin(Parent) ->
    Parent ! {pinned, self()},
    receive release -> ok end.
