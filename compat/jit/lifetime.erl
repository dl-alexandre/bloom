%% I13. Read distinct old binaries across native calls, scheduler handoffs,
%% slot reuse, transfers to other processes, full collections and literal purge.
-module(lifetime).
-export([run/0]).
-compile({no_inline,[read/1]}).
read(<<N:32,_/binary>>) -> N.
keys(N) -> [<<I:32,0:2016>> || I <- lists:seq(N,N+255)].
walk([],A) -> A;
walk([H|T],A) -> walk(T,A+read(H)).
verify(K,N) ->
    Expected = 256*N + 32640,
    Expected = walk(K,0),
    Expected = walk(K,0),
    ok.

native_check(K) ->
    ok = native:loaded(),
    verify(K,1),
    X = hd(K),
    {_,Out} = native:run([{6,0,0,1},{7,0,0,2}],erlang:make_tuple(16,X)),
    1 = read(element(2,Out)),
    X = element(3,Out),
    verify(K,1).

literal_check(K) ->
    {module,held_literal} = code:load_file(held_literal),
    B = held_literal:value(),
    verify(K,1),
    123456 = read(B),
    true = code:delete(held_literal),
    code:purge(held_literal),
    123456 = read(B),
    verify(K,1),
    {module,held_literal} = code:load_file(held_literal),
    B = held_literal:value(),
    123456 = read(B),
    verify(K,1).

gc_count() ->
    {garbage_collection,L} = process_info(self(),garbage_collection),
    {minor_gcs,N} = lists:keyfind(minor_gcs,1,L),
    N.
travel(_,0,_,_,M,B) -> {M,B};
travel(K,N,Last,Seen,M,B) ->
    S = erlang:system_info(scheduler_id),
    Bit = 1 bsl S,
    1 = read(hd(K)),
    2 = read(hd(tl(K))),
    D = case S /= Last andalso Last /= 0 of true -> 1; false -> 0 end,
    R = case D == 1 andalso (Seen band Bit) /= 0 of true -> 1; false -> 0 end,
    erlang:yield(),
    travel(K,N-1,S,Seen bor Bit,M+D,B+R).
receiver() ->
    receive {P,K,S} ->
        Other = case S /= erlang:system_info(scheduler_id) of true -> 1; false -> 0 end,
        erlang:garbage_collect(),
        verify(K,1),
        Start = gc_count(),
        {M,R} = travel(K,12,0,0,0,0),
        Same = case gc_count() == Start of true -> 1; false -> 0 end,
        verify(K,1),
        P ! {self(),Other,M,R,Same}
    end.
messages(K) ->
    Workers = [spawn_link(fun receiver/0) || _ <- lists:seq(1,64)],
    S = erlang:system_info(scheduler_id),
    verify(K,1),
    [W ! {self(),K,S} || W <- Workers],
    T = lists:foldl(fun(W,{A,B,C,D}) ->
        receive {W,Other,M,R,Same} -> {A+Other,B+M*Same,C+R*Same,D+Same} end
    end,{0,0,0,0},Workers),
    verify(K,1),
    T.

one(N) ->
    K = keys(N),
    erlang:garbage_collect(),
    verify(K,N),
    verify(lists:reverse(K),N).
reuse(N) ->
    {P,R} = spawn_monitor(fun() -> one(N) end),
    receive {'DOWN',R,process,P,normal} -> ok end,
    [_,Slot,_] = string:lexemes(pid_to_list(P),"<.>"),
    Slot.
run() ->
    K = keys(1),
    erlang:garbage_collect(),
    verify(K,1),
    native_check(K),
    literal_check(K),
    {Other,Moved,Back,Same} = messages(K),
    Slots = [reuse(1000+I) || I <- lists:seq(1,64)],
    verify(K,1),
    erlang:garbage_collect(),
    verify(K,1),
    io:format("lifetime ok ~B ~B ~B ~B ~B~n",[Other,Moved,Back,Same,64-length(lists:usort(Slots))]).
