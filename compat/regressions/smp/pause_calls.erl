%% I9, I13. A library lock spans a dirty question during code replacement.
-module(pause_calls).
-export([run/1, handoff/0]).
-nifs([slow/0, ordinary/0, wait_fun/0, ready/0, put_fun/1]).

slow() -> error(no_library).
ordinary() -> error(no_library).
wait_fun() -> error(no_library).
ready() -> error(no_library).
put_fun(_) -> error(no_library).

handoff() ->
    ok = erlang:load_nif("./pause_calls",0),
    Parent = self(),
    P = spawn_link(fun() -> Parent ! {self(),wait_fun()} end),
    wait_ready(),
    {module,pause_target} = code:load_file(pause_target),
    2 = put_fun(pause_target:make(42)),
    receive {P,B} -> F = binary_to_term(B), {new,42} = F() end,
    erlang:display(handoff_ok).

wait_ready() ->
    case ready() of 0 -> erlang:yield(), wait_ready(); 1 -> ok end.

run(N) ->
    ok = erlang:load_nif("./pause_calls",0),
    {pause_target,B,Path} = code:get_object_code(pause_target),
    Parent = self(),
    Workers = [spawn_link(fun() -> calls(Parent,Kind) end)
               || Kind <- [slow,ordinary,ordinary,ordinary,ordinary,ordinary]],
    lists:foreach(fun(I) ->
        [P ! I || P <- Workers],
        {module,pause_target} = code:load_binary(pause_target,Path,B),
        true = code:soft_purge(pause_target),
        [receive {P,I,done} -> ok end || P <- Workers]
    end, lists:seq(1,N)),
    [P ! stop || P <- Workers],
    erlang:display({pause_ok,N}).

calls(Parent,Kind) ->
    receive
        stop -> ok;
        I ->
            Result = case Kind of slow -> slow(); ordinary -> ordinary() end,
            Parent ! {self(),I,Result},
            calls(Parent,Kind)
    end.
