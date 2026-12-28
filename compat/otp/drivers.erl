%% Random calls of the functions of `erl_driver`, through the driver driver.c. compare.py runs this on OTP and on the VM.
%% steps.erl says how. Round 0 has what is not random: loading and unloading, drivers that a driver brings along, owners.
-module(drivers).
-export([again/0, one_round/1, drivers/0]).
-import(steps, [attempt/1, in_another/1, pick/2, plain/1, random/2, many/3]).

drivers() -> steps:print(?MODULE, 1000), say_cases().
again() -> steps:again(?MODULE).
say_cases() -> [erlang:display_string(stdout, lists:flatten([F, $\s, integer_to_list(N), $\s, integer_to_list(erlang:phash2(Said, 1 bsl 32)), $\n])) || {F, N, Said} <- cases()], ok.

directory() -> os:getenv("DRIVERS").
loaded() -> case lists:member("driver", element(2, erl_ddll:loaded_drivers())) of true -> ok; false -> ok = erl_ddll:load(directory(), "driver") end.

%% ---- random steps

one_round(0) -> cases();
one_round(S) ->
    loaded(),
    Me = self(),
    {_, M} = spawn_monitor(fun() -> process_flag(trap_exit, true), Me ! {lines, lines(S)} end),
    Lines = receive {lines, L} -> receive {'DOWN', M, _, _, normal} -> L end; {'DOWN', M, _, _, Why} -> [{"drivers:ended", steps:number(S, 0), Why}] end,
    Lines ++ [{"drivers:left", steps:number(S, 99), notes("s")}].

%% What the driver noted when it could tell nobody. It may take a while until it did all it has to.
notes(Until) -> notes(Until, "", 400).
notes(Until, Had, N) ->
    P = open_port({spawn_driver, "driver of notes"}, []),
    "/40 " ++ New = port_control(P, 0, [40, 0, 0]),
    port_close(P),
    %% A caller trapping exits must not see how many times we polled.
    receive {'EXIT', P, normal} -> ok after 0 -> ok end,
    All = Had ++ [C || C <- New, C =/= $\s, C =/= $|, C =/= $0],
    Many = fun(Of) -> length([C || C <- All, lists:member(C, Of)]) end,
    case Many(Until) >= length(Until) andalso Many("c") >= Many("p") of
        true -> {lists:sort(All), left(100)};
        false when N =:= 0 -> {late, lists:sort(All)};
        false -> receive after 2 -> notes(Until, All, N - 1) end
    end.
%% No port of the driver may stay.
left(N) ->
    case [I || I <- [erl_ddll:info(driver, port_count)], I > 0] of
        [_] when N > 0 -> receive after 2 -> left(N - 1) end;
        Some -> Some
    end.

lines(S) ->
    {Settings, S1} = pick([[], [], [binary], [{packet, 1}], [{packet, 2}, binary], [{packet, 4}], [{line, 7}], [{line, 20}, binary], [eof], [eof, binary], [in], [out], [in, out, stream],
        [{busy_limits_msgq, {50, 100}}], [{busy_limits_msgq, disabled}], [{parallelism, true}]], S * 7919 + 1),
    {Name, S2} = pick([{spawn, "driver"}, {spawn, "driver b"}, {spawn_driver, "driver   and  more "}, {spawn_driver, <<"driver b">>}], S1),
    P = open_port(Name, Settings),
    {Lines, S3} = lists:mapfoldl(fun(I, SI) -> {{What, Said}, S9} = one(P, SI), {{"drivers:" ++ What, steps:number(S, I), Said}, S9} end, S2, lists:seq(1, 50)),
    {Last, _} = last(P, S3),
    [{"drivers:open", steps:number(S, 0), {Name, Settings}} | Lines] ++ [{"drivers:last", steps:number(S, 60), Last}].

one(P, S) ->
    {What, S1} = random(14, S),
    if
        What < 8 ->
            {All, S2} = group(S1), {Command, S3} = pick([0, 0, 1, 1, 2, 99], S2),
            %% 2 does not say what is to come.
            Steps = [Step || [N | _] = Step <- All, Command =/= 2 orelse not lists:member(N, [26, 28, 31, 32, 33])],
            {{"control", {Command, Steps, control(P, Command, Steps)}}, S3};
        What < 10 ->
            {Data, S2} = data(3, S1), {Options, S3} = pick([[], [nosuspend], [nosuspend], [force], [force, nosuspend], [other]], S2),
            %% A busy one would let us wait.
            Do = case busy(P) of true -> [nosuspend]; false -> Options end,
            {{"command", {Data, Do, attempt(fun() -> port_command(P, Data, Do) end), answered(P)}}, S3};
        What < 11 -> {Data, S2} = data(2, S1), case busy(P) of true -> ok; false -> P ! {self(), {command, Data}} end, {{"message", {Data, answered(P)}}, S2};
        What < 12 -> {Term, S2} = calls:term(2, S1), {Command, S3} = pick([0, 1, 1, 2, 3, 4, 5], S2), {{"call", {Command, Term, attempt(fun() -> erlang:port_call(P, Command, Term) end)}}, S3};
        What < 13 -> {Item, S2} = pick([name, links, connected, input, output, queue_size, registered_name, os_pid, monitors, monitored_by, parallelism, locking, none], S1),
            {{"info", {Item, attempt(fun() -> plain(erlang:port_info(P, Item)) end)}}, S2};
        true -> {Term, S2} = calls:term(2, S1), {{"data", {Term, attempt(fun() -> erlang:port_set_data(P, Term) end), attempt(fun() -> erlang:port_get_data(P) =:= Term end)}}, S2}
    end.
busy(P) -> not lists:member({P, true}, [{P, attempt(fun() -> port_command(P, "", [nosuspend]) end)}]).

%% After its answer everything has come that the port said before.
answered(P) -> control(P, 0, []).
control(P, Command, Steps) ->
    Said = attempt(fun() -> port_control(P, Command, lists:flatten(Steps)) end),
    Text = if is_binary(Said) -> binary_to_list(Said); true -> Said end,
    Due = case is_list(Text) andalso lists:reverse(lists:takewhile(fun(C) -> C =/= $| end, lists:reverse(Text))) of [_ | _] = Number -> list_to_integer(Number); _ -> 0 end,
    Later = [receive {done, _, _} = M -> M; {read, _, _} = M -> M after 5000 -> late end || _ <- lists:seq(1, Due)],
    Children = [A rem 3 || [26, A, B] <- Steps, B rem 5 =/= 0, is_list(Text)],
    {Said, lists:sort(Later), plain(child_exits(Children, inbox(), []))}.

%% I6, I7. Each second port sends data before its own exit. Different ports may
%% exit in either order, even after the maker's reply. Keep the actual identities
%% until we have checked the reasons, reporting exits in creation order.
child_exits([], Messages, []) -> Messages;
child_exits([], Messages, Exits) -> Messages ++ lists:reverse(Exits);
child_exits([How | Rest], [{Q, {data, "from the second one"}} = M | Tail], Exits) when is_port(Q) ->
    case How of
        0 -> [M | child_exits(Rest, Tail, Exits)];  %% driver_exit unlinks first
        _ ->
            Why = case How of 1 -> second; 2 -> normal end,
            Exit = {'EXIT', Q, Why},
            Others = case lists:keytake(Q, 2, Tail) of
                {value, Exit, Left} -> Left;
                false -> receive {'EXIT', Q, _} = E -> Exit = E, Tail after 5000 -> error({missing, Exit}) end
            end,
            [M | child_exits(Rest, Others, [Exit | Exits])]
    end;
child_exits(Children, [M | Tail], Exits) -> [M | child_exits(Children, Tail, Exits)].

inbox() -> receive X -> [X | inbox()] after 0 -> [] end.

%% Some steps, and at the end those the driver finishes later.
group(S) ->
    {First, S1} = many(4, fun(SI) -> step([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 11, 12, 13, 14, 15, 16, 16, 17, 17, 18, 18, 19, 19, 20, 21, 22, 22, 23, 24, 25, 26, 28, 29, 34, 35, 36, 37, 38], SI) end, S),
    {Later, S2} = many(2, fun(SI) -> step([31, 32, 32, 33], SI) end, S1),
    {Timer, S3} = pick([[], [], [{30, 5, 0}]], S2),
    {[[A, B, C] || {A, B, C} <- First ++ case lists:keymember(31, 1, Later) of true -> []; false -> Timer end ++ once(Later)], S3}.
once([{32, _, _} = H | T]) -> [H | once(T)];
once([{N, _, _} = H | T]) -> [H | once(lists:keydelete(N, 1, T))];
once([]) -> [].
step(Some, S) -> {What, S1} = pick(Some, S), {A, S2} = random(256, S1), {B, S3} = random(256, S2), {{What, A, B}, S3}.

data(0, S) -> {N, S1} = random(256, S), {N, S1};
data(Depth, S) ->
    {What, S1} = random(7, S), {N, S2} = random(300, S1),
    if
        What < 2 -> {binary:copy(<<N>>, N), S2};
        What < 3 -> <<_:3/binary, Part/binary>> = binary:copy(<<"some bytes">>, N div 10 + 1), {Part, S2};
        What < 4 -> {lists:duplicate(N div 10, N band 255), S2};
        What < 5 -> pick([[], <<>>, "text", [300], atom, <<1:3>>, [$a | b], [$a | <<"b">>]], S2);
        true -> many(4, fun(SI) -> data(Depth - 1, SI) end, S2)
    end.

last(P, S) ->
    {What, S1} = random(9, S), {Steps, S2} = many(2, fun(SI) -> step([0, 5, 7, 9], SI) end, S1),
    Before = control(P, 0, [[A, B, C] || {A, B, C} <- Steps]),
    Said = if
        What < 6 -> control(P, What band 1, [44, What, 0]);
        What < 7 -> attempt(fun() -> port_close(P) end);
        What < 8 -> P ! {self(), close}, receive {P, closed} -> closed; {P, eof} -> eof after 3000 -> late end;
        true -> exit(P, some_reason)
    end,
    %% After `eof` it is still there, and closed only by this.
    Closed = attempt(fun() -> port_close(P) end),
    Gone = attempt(fun() -> port_command(P, "x") end),
    {{What, Steps, Before, plain(Said), Closed, Gone, 
        %% While it writes what is left, in OTP these may still reach it or not.
        if What < 6, Closed =/= true -> [attempt(fun() -> port_control(P, 0, []) end), erlang:port_info(P)]; true -> [] end, if What =:= 8 -> exits(P); true -> none end, plain(inbox())}, S2}.
exits(P) -> receive {'EXIT', P, Why} -> Why after 3000 -> late end.

%% ---- what is not random

cases() ->
    loaded(),
    process_flag(trap_exit, true),
    All = [
        {"load", fun loading/0},
        {"unload", fun unloading/0},
        {"unload", fun killing/0},
        {"unload", fun waiting/0},
        {"added", fun added/0},
        {"errors", fun() -> P = open(), [control(P, 0, [38, A, 0]) || A <- lists:seq(0, 255)] end},
        {"owner", fun owner/0},
        {"owner", fun other_owner/0},
        {"busy", fun busy/0},
        {"busy", fun queued/0},
        {"watch", fun watching/0},
        {"names", fun names/0},
        {"open", fun() -> [plain(attempt(fun() -> open_port(N, O) end)) || {N, O} <- [{{spawn_driver, "drive"}, []}, {{spawn_driver, "driver"}, [other]}, {{spawn_driver, driver}, []}, {{spawn_driver, ""}, []}, {{spawn_driver, [300]}, []},
            {{spawn_driver, "driver"}, [{line, -1}]}, {{spawn_driver, "driver"}, [{packet, 3}]}, {{spawn_driver, "driver"}, [{args, []}]}, {{spawn_driver, "driver"}, [{busy_limits_port, {1, 3}}]}, {{spawn_driver, "driver"}, [exit_status]}, {{spawn_driver, "driver"}, a}]] end},
        {"flags", fun() -> P = open(), [control(P, 0, [20, A, 0, 21, 0, 0]) || A <- [0, 1]] end},
        {"queue", fun() -> P = open(), [control(P, 0, [Step, A, B, 13, 0, 0, Step, B, A, 11, C, 0]) || Step <- [5, 6, 7, 8, 9, 10], {A, B, C} <- [{0, 0, 0}, {3, 0, 1}, {0, 200, 60}, {255, 255, 255}]] end},
        {"callbacks", fun callbacks/0},
        {"joined", fun joined/0},
        {"locked", fun locking/0},
        {"waits", fun() -> P = open(), [control(P, 0, [45, 0, 0]) || _ <- lists:seq(1, 10)] end}
    ],
    [begin
        Said = in_another(fun() -> process_flag(trap_exit, true), Do() end),
        %% The one that asked is gone, and with it its ports.
        {"drivers:" ++ Name, I, {plain(Said), left(400)}}
    end || {I, {Name, Do}} <- lists:zip(lists:seq(1, length(All)), All)].
%% I6. Two children can answer during control. Neither can consume the timer's
%% reply, and even two identical completions must both be delivered.
callbacks() ->
    P = open(),
    lists:foreach(fun(_) ->
        {_, [{done, taken, 2}, {done, taken, 2}, {done, timeout, 0}], [{thread, 0}, {thread, 1}, {thread, 2}]} =
            control(P, 0, [[28, 1, 1], [28, 1, 0], [34, 2, 1], [31, 3, 0]])
    end, lists:seq(1, 16)),
    port_close(P).

%% I6, I7. After the join, neither the marker nor the control reply may pass a thread's sends.
joined() ->
    P = open(),
    Expected = lists:seq(0, 255),
    lists:foreach(fun(_) ->
        "/46 0 |0" = port_control(P, 0, [46, 255, 0]),
        Expected = inbox()
    end, lists:seq(1, 64)),
    port_close(P).

open() -> open_port({spawn_driver, "driver"}, []).
text(Code) -> lists:flatten(erl_ddll:format_error(Code)).
info(Name) -> [{I, attempt(fun() -> erl_ddll:info(Name, I) end)} || I <- [processes, driver_options, port_count, linked_in_driver, permanent, awaiting_load, awaiting_unload, other]].
is_loaded(Name) -> lists:member(Name, element(2, erl_ddll:loaded_drivers())).

loading() ->
    %% While this port is open the driver cannot be loaded again. Without it that would be a matter of time.
    D = directory(), P = open(),
    Said = [case attempt(fun() -> erl_ddll:try_load(Path, Name, Options) end) of {error, Why} -> {error, attempt(fun() -> text(Why) end)}; Said -> Said end || {Path, Name, Options} <- [
        {D, "absent", []}, {D, "misnamed", []}, {D, driver, []}, {D, "driver", [other]}, {D, "driver", [{driver_options, [kill_ports]}]}, {D, "driver", [{driver_options, [other]}]},
        {D, "driver", [{monitor, pending}]}, {D, "driver", [{reload, pending}]}, {D, "driver", []}, {D ++ "/.", "driver", []}, {[D | <<"/">>], ["dri", <<"ver">>], []}, {17, "driver", []}, {D, 17, []}]],
    port_close(P),
    [Said, told()] ++ info("driver") ++ info("absent") ++ info("ram_file_drv") ++ [is_loaded("driver"), is_loaded("absent"), erl_ddll:unload("driver"), erl_ddll:unload("absent"), attempt(fun() -> erl_ddll:try_unload("driver", []) end)].

%% All that is said about a driver until nothing more comes.
told() -> receive {Kind, R, driver, Name, What} when is_reference(R) -> [{Kind, Name, What} | told()] after 100 -> [] end.
unloading() ->
    %% The process of the round is a user of the driver, too. So this one has its own.
    D = directory(), "other" = "other",
    A = erl_ddll:load(D, "locked"),
    B = erl_ddll:load(D, "locked"),
    _ = [erl_ddll:monitor(driver, {"locked", W}) || W <- [loaded, unloaded, unloaded_only]],
    Before = told(),
    C = [erl_ddll:try_unload("locked", [{monitor, pending}]) || _ <- "abc"],
    [A, B, Before, plain(C), told(), info("locked"), plain(erl_ddll:try_load(D, "locked", [{monitor, pending_driver}])), told(),
        in_another(fun() -> [erl_ddll:load(D, "locked"), info("locked")] end), told(), info("locked"), erl_ddll:unload_driver("locked"), told(), is_loaded("locked")].
killing() ->
    D = directory(),
    A = erl_ddll:load_driver(D, "locked"),
    P = open_port({spawn_driver, "locked"}, []), Q = open_port({spawn_driver, "locked"}, [eof]),
    port_command(Q, "queued"), port_control(Q, 0, [5, 200, 0]),
    B = plain(erl_ddll:try_unload("locked", [kill_ports, {monitor, pending_driver}])),
    [A, B, attempt(fun() -> open_port({spawn_driver, "locked"}, []) end), told(), exits(P), exits(Q), is_loaded("locked"), plain(inbox())].
waiting() ->
    D = directory(),
    A = erl_ddll:load(D, "locked"),
    P = open_port({spawn_driver, "locked"}, []),
    B = plain(erl_ddll:try_unload("locked", [{monitor, pending_driver}])),
    I = info("locked"),
    C = attempt(fun() -> open_port({spawn_driver, "locked"}, []) end),
    Before = told(),
    Again = plain(erl_ddll:try_load(D, "locked", [])),
    After = told(),
    E = plain(erl_ddll:try_unload("locked", [{monitor, pending_driver}])),
    port_close(P),
    [A, B, I, plain(C), Before, Again, After, E, told(), is_loaded("locked")].
locking() ->
    A = erl_ddll:load(directory(), "locked"),
    P = open_port({spawn_driver, "locked"}, []),
    Said = control(P, 0, [43, 0, 0, 43, 0, 0]),
    [A, Said, info("locked"), plain(erl_ddll:try_unload("locked", [{monitor, pending}])), plain(erl_ddll:try_load(directory(), "locked", [{reload, pending}])), port_close(P), is_loaded("locked"), told()].

added() ->
    P = open(),
    Names = ["test_late", "test_late wrong", "test_late no", "test_plain", "test_plain errno", "test_plain general", "test_plain badarg"],
    Before = [plain(attempt(fun() -> open_port({spawn_driver, N}, []) end)) || N <- Names],
    control(P, 0, [39, 0, 0]),
    Open = [attempt(fun() -> open_port({spawn_driver, N}, [binary]) end) || N <- Names],
    Said = [begin port_command(Q, ["some", [<<" bytes">>, $!]]), receive {Q, {data, D}} -> D after 3000 -> late end end || Q <- Open, is_port(Q)],
    Info = [info("test_late"), info("test_plain"), is_loaded("test_late")],
    [port_close(Q) || Q <- Open, is_port(Q)],
    Gone = [control(P, 0, [Step, 0, 0]) || Step <- [41, 42, 41]],
    [Before, plain(Open), Said, plain(Info), Gone, [plain(attempt(fun() -> open_port({spawn_driver, N}, []) end)) || N <- Names], plain(inbox())].

owner() ->
    P = open(), Me = self(),
    A = attempt(fun() -> port_connect(P, P) end),
    Other = spawn_link(fun() -> receive {P, {data, D}} -> Me ! {other, D} end, receive stop -> ok end end),
    B = port_connect(P, Other),
    port_control(P, 0, [0, 9, 0]),
    C = [receive {other, D} -> D after 3000 -> late end, plain(erlang:port_info(P, connected)), plain(erlang:port_info(P, links)), port_command(P, "of another"), plain(attempt(fun() -> port_close(P) end))],
    Other ! stop,
    [A, B, C, exits(P), plain(inbox())].
other_owner() ->
    P = open(), Me = self(),
    Other = spawn(fun() -> receive {P, connected} -> Me ! wrong; {P, {data, D}} -> Me ! {other, D} end, P ! {self(), {connect, Me}}, receive {P, connected} -> Me ! connected end end),
    P ! {Me, {connect, Other}},
    A = receive X -> X after 3000 -> late end,
    port_control(P, 0, [0, 9, 0]),
    B = [receive {other, D2} -> D2 after 3000 -> late end, receive connected -> connected after 3000 -> late end],
    P ! {Other, {command, "not from its owner"}},
    C = exits(P),
    Q = open(), Q ! {self(), other}, E = exits(Q),
    R = open(), R ! what, F = exits(R),
    plain([A, B, C, E, F, inbox()]).

busy() ->
    P = open(), Me = self(),
    control(P, 0, [22, 1, 0]),
    A = [port_command(P, "x", [nosuspend]), attempt(fun() -> port_command(P, "x", [force]) end)],
    Pids = [begin W = spawn(fun() -> Me ! {I, port_command(P, [$0 + I])} end), wait_for(W, suspended), W end || I <- [1, 2, 3]],
    B = inbox(),
    port_control(P, 0, [22, 0, 0]),
    C = [receive {I, Said} -> Said after 3000 -> late end || I <- [1, 2, 3]],
    %% Several may go on at once then.
    {_, _, Came} = control(P, 0, []), E = lists:sort(Came),
    control(P, 0, [22, 1, 0]),
    %% One that waits for a port that goes.
    {_, M} = spawn_monitor(fun() -> Me ! {self(), attempt(fun() -> port_command(P, "never") end)} end),
    receive after 20 -> ok end,
    F = port_close(P),
    G = [receive {Pid, Said} when is_pid(Pid) -> Said after 3000 -> late end, receive {'DOWN', M, _, _, Why} -> Why after 3000 -> late end],
    plain([length(Pids), A, B, C, E, F, G]).
queued() ->
    P = open_port({spawn_driver, "driver"}, [{busy_limits_msgq, {300, 400}}]),
    [control(P, 0, [23, 0, 0]), control(P, 0, [23, 1, 1]), control(P, 0, [23, 4, 2]), control(P, 0, [23, 0, 0]), control(P, 0, [23, 200, 19]), control(P, 0, [23, 0, 0]),
        [begin control(P, 0, [Step, 0, 0]), {port_command(P, "x", [nosuspend]), erlang:port_info(P, queue_size)} end || Step <- [21, 5, 21]],
        [begin control(P, 0, [5, 150, 0]), {port_command(P, "x", [nosuspend]), erlang:port_info(P, queue_size)} end || _ <- "abcd"]].
wait_for(Pid, Status) -> case process_info(Pid, status) of {_, Status} -> ok; undefined -> ok; _ -> receive after 1 -> wait_for(Pid, Status) end end.

watching() ->
    P = open(),
    _ = notes("", "", 400),
    Seen = [begin
        {_, M} = spawn_monitor(fun() -> port_control(P, 0, Steps) end), receive {'DOWN', M, _, _, _} -> ok end,
        notes(Until)
    end || {Steps, Until} <- [{[24, 1, 0], "x"}, {[24, 0, 0], ""}, {[24, 1, 0], "x"}]],
    %% And the other way round.
    M1 = erlang:monitor(port, P), M2 = erlang:monitor(port, P), true = erlang:demonitor(M2),
    Info = [erlang:port_info(P, monitored_by), erlang:port_info(P, monitors)],
    port_close(P),
    [Seen, plain(Info), receive {'DOWN', M1, port, P, Why} -> Why after 3000 -> late end, begin M3 = erlang:monitor(port, P), receive {'DOWN', M3, port, P, Why3} -> Why3 after 3000 -> late end end, plain(inbox())].

names() ->
    P = open(),
    A = [register(of_a_port, P), whereis(of_a_port) =:= P, port_command(of_a_port, "to a name"), control(of_a_port, 0, [0, 5, 0]), erlang:port_info(of_a_port, registered_name), erlang:port_info(P, registered_name)],
    of_a_port ! {self(), {command, "to its name"}},
    B = control(P, 0, []),
    C = [attempt(fun() -> register(of_another, P) end), attempt(fun() -> of_a_port ! other end)],
    E = exits(P),
    plain([A, B, C, E, whereis(of_a_port), lists:member(of_a_port, registered()), attempt(fun() -> port_command(of_a_port, "gone") end), attempt(fun() -> of_a_port ! gone end), exits(P), inbox()]).
