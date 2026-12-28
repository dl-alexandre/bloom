-module(?TARGET).
-export([public/0, save/0, pin/1]).
-ifdef(INIT).
-on_load(init/0).
init() -> ?INIT.
-endif.
public() -> {?TARGET, ?REV}.
save() -> fun() -> {?TARGET, ?REV} end.
pin(Owner) ->
    Owner ! {pinned, self()},
    receive release -> ok end.
