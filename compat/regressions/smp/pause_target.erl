-module(pause_target).
-export([make/1]).
make(X) -> fun() -> {new,X} end.
