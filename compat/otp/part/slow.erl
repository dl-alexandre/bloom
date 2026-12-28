-module(slow).
-export([load/1]).
load(Parent) -> erlang:load_nif("./slow", Parent).
