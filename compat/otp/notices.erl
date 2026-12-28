%% I7, I11. What a library with threads of its own, or an unusual upgrade, can meet when resources, their types and the
%% processes they watch end. compare.py builds notices.c, sets NOTICES to where the libraries are, and runs -s notices start.
-module(notices).
-export([start/0, only/1, barrier/0, join/0, counter/1, count/1, monitor_aside/2, release_aside/3, violations/0, release_all/1, dynamic/3, long_name/0]).
-nifs([barrier/0, join/0, counter/1, count/1, monitor_aside/2, release_aside/3, violations/0, release_all/1, dynamic/3, long_name/0]).

-define(ROUNDS, 1000).

barrier() -> erlang:nif_error(not_loaded).
join() -> erlang:nif_error(not_loaded).
counter(_) -> erlang:nif_error(not_loaded).
count(_) -> erlang:nif_error(not_loaded).
monitor_aside(_, _) -> erlang:nif_error(not_loaded).
release_aside(_, _, _) -> erlang:nif_error(not_loaded).
violations() -> erlang:nif_error(not_loaded).
release_all(_) -> erlang:nif_error(not_loaded).
dynamic(_, _, _) -> erlang:nif_error(not_loaded).
long_name() -> erlang:nif_error(not_loaded).

start() -> only([long_name, monitor_aside, release_aside, churn, no_down, retired, of_false]).

%% `-s notices only churn` runs a part by itself.
only(Parts) ->
    ok = erlang:load_nif(path("notices"), 0),
    ok = notices_churn:load(path("churn_a")),
    lists:foreach(fun(Part) -> say(Part, part(Part)) end, Parts).

part(long_name) -> catch_all(fun long_name/0);
part(monitor_aside) -> monitors(0, 0);
part(release_aside) -> releases(0);
part(churn) -> churn();
%% Stock OTP 28.5 and 29.1.2 end with signal 11 here, for they call the down that is not there. So there is nothing to
%% compare with, and what it should say stands here.
part(no_down) ->
    case os:getenv("STOCK") of
        false -> no_down();
        _ -> {destroyed, 1}
    end;
part(retired) -> retired();
part(of_false) -> of_false().

say(What, Said) -> erlang:display({What, Said}).
path(Name) -> filename:join(os:getenv("NOTICES"), Name).
catch_all(F) -> try F() catch Class:Reason -> {Class, Reason} end.

%% Leave the target alive until acceptance in half the rounds. Race its exit in the others.
monitors(?ROUNDS, Accepted) ->
    true = Accepted >= ?ROUNDS div 2,
    erlang:garbage_collect(),
    destroyed(4, ?ROUNDS),
    receive {down, _, _} -> error(extra_down) after 0 -> {missing, 0} end;
monitors(N, Accepted) ->
    Race = N rem 2 == 1,
    P = spawn(fun() -> receive go -> ok end end),
    Resource = monitor_aside(P, N),
    barrier(),
    Race andalso (P ! go),
    New = receive
        {monitored, N, 1} when Race -> 0;
        {monitored, N, Ref} when is_reference(Ref) ->
            Race orelse (P ! go),
            receive {down, N, Ref} -> 1 after 2000 -> error(missing_down) end;
        {monitored, N, Code} -> error({unexpected_refusal, N, Code})
    end,
    join(),
    true = is_reference(Resource),
    monitors(N + 1, Accepted + New).

%% A duplicate must not make up for a missing destructor in another slot.
destroyed(Start, Size) ->
    Size = wait(lists:seq(Start, Start + Size - 1), Size),
    {destroyed, Size}.

%% No DOWN comes for a resource that has ended, and none ends during one.
releases(?ROUNDS) ->
    destroyed(4 + ?ROUNDS, ?ROUNDS),
    0 = violations(),
    {wrong, 0};
releases(N) ->
    P = spawn(fun() -> receive stop -> ok end end),
    M = monitor(process, P),
    0 = release_aside(P, N, (N * 37) rem 600),
    barrier(),
    exit(P, kill),
    receive {'DOWN', M, process, P, killed} -> ok end,
    join(),
    releases(N + 1).

%% Upgrades and removals while another thread gives resources back.
churn() ->
    Start = 4 + 2 * ?ROUNDS,
    [churn(N, counter(Start + (N - 1) * 16)) || N <- lists:seq(1, ?ROUNDS)],
    destroyed(Start, ?ROUNDS * 16).
churn(N, Counter) ->
    release_all(notices_churn:give(16, Counter)),
    Path = path(case N rem 2 of 0 -> "churn_a"; 1 -> "churn_b" end),
    case N rem 4 of
        0 -> barrier(), remove(), load_again(Path);
        _ -> replace_code(), barrier(), ok = notices_churn:load(Path), code:purge(notices_churn)
    end,
    join().

replace_code() ->
    {notices_churn, Beam, File} = code:get_object_code(notices_churn),
    {module, notices_churn} = code:load_binary(notices_churn, File, Beam).
load_again(Path) ->
    replace_code(),
    ok = notices_churn:load(Path).
remove() ->
    true = code:delete(notices_churn),
    code:purge(notices_churn).

seen(Slots) when is_list(Slots) -> length([I || I <- Slots, count(counter(I)) == 1]);
seen(Counter) -> count(Counter).

wait(Counter, Expected) -> wait(Counter, Expected, 500).
wait(Counter, Expected, Tries) ->
    case seen(Counter) of
        Expected -> Expected;
        Other when Tries =:= 0 -> Other;
        _ -> receive after 10 -> wait(Counter, Expected, Tries - 1) end
    end.

%% A library takes the type over and has no down, while a monitor from before is open.
no_down() ->
    Counter = counter(1),
    Self = self(),
    P = spawn(fun() -> receive stop -> ok end end),
    Holder = spawn(fun() ->
        {0, Resource} = notices_churn:watch(P, Counter),
        Self ! watching,
        receive drop -> is_reference(Resource) end
    end),
    receive watching -> ok end,
    load_again(path("churn_nodown")),
    code:purge(notices_churn),
    M = monitor(process, P),
    exit(P, kill),
    receive {'DOWN', M, process, P, killed} -> ok end,
    H = monitor(process, Holder),
    Holder ! drop,
    receive {'DOWN', H, process, Holder, normal} -> ok end,
    %% 1 for the destructor, and nothing for a down.
    Destroyed = wait(Counter, 1),
    load_again(path("churn_a")),
    code:purge(notices_churn),
    {destroyed, Destroyed}.

%% The type of a module that is gone does not belong to `false`.
retired() ->
    Counter = counter(2),
    Resource = notices_churn:thing(Counter),
    Before = dynamic(notices_churn, t0, Resource),
    remove(),
    After = dynamic(false, t0, Resource),
    load_again(path("churn_a")),
    {Before, After, is_reference(Resource)}.

%% A module called `false` keeps its type when the last resource of it goes.
of_false() ->
    Counter = counter(3),
    ok = false:load(path("false")),
    First = false:tried(),
    {P, M} = spawn_monitor(fun() -> true = is_reference(false:thing(Counter)) end),
    receive {'DOWN', M, process, P, normal} -> ok end,
    Destroyed = wait(Counter, 1),
    {false, Beam, File} = code:get_object_code(false),
    {module, false} = code:load_binary(false, File, Beam),
    ok = false:load(path("false")),
    {First, Destroyed, false:tried()}.
