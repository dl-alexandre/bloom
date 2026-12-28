-module(retired_test).
-export([make/0]).
-ifdef(REPLACEMENT).
make() -> fun() -> exit(replaced) end.
-else.
make() -> fun() -> exit(executed) end.
-endif.
