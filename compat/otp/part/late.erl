-module(late).
-export([load/0]).
load() -> erlang:load_nif("./late", 0).
