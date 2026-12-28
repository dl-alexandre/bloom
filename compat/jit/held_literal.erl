-module(held_literal).
-export([value/0]).
value() -> <<123456:32,0:2016>>.
