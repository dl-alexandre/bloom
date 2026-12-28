-module(init_target).
-on_load(init/0).
-export([ready/0]).
init() -> ok.
ready() -> ready.
