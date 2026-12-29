%% I7 I9. Live loopback observations. Keep the result of each attempt,
%% including failed transfers, separate from the deterministic simulations.
-module(closed_peer).
-export([run/0]).

run() ->
    N = erlang:system_info(schedulers_online),
    Load = [spawn_link(fun load/0) || _ <- lists:seq(1, N)],
    try
        [begin
             Rows = [attempt(Mode) || _ <- lists:seq(1, 300)],
             [erlang:display({peer,N,Mode,I,Result,First,Second}) ||
                 {I,{Result,First,Second}} <- lists:enumerate(Rows)]
         end || Mode <- [direct,poll]]
    after
        [P ! stop || P <- Load]
    end,
    halt().

load() ->
    receive stop -> ok after 0 -> load() end.

attempt(Mode) ->
    Parent = self(),
    IP = {127,0,0,1},
    {ok,L} = gen_tcp:listen(0, [binary,{ip,IP},{active,true}]),
    {ok,Port} = inet:port(L),
    Server = spawn_link(fun() ->
        {ok,S} = gen_tcp:accept(L),
        receive go -> ok end,
        case Mode of poll -> erlang:port_info(S, connected); direct -> ok end,
        case gen_tcp:controlling_process(S, Parent) of
            ok -> Parent ! {transferred,self(),S};
            {error,_} ->
                %% Record what was already visible to the old owner.
                First = input(S,0),
                Parent ! {failed,self(),First,input(S,0)}
        end
    end),
    {ok,C} = gen_tcp:connect(IP, Port, [{active,false}]),
    ok = gen_tcp:send(C, <<"hello">>),
    ok = gen_tcp:close(C),
    Server ! go,
    Result = receive
        {transferred,Server,S} ->
            First = input(S,100000),
            Second = input(S,100000),
            gen_tcp:close(S),
            {ok,First,Second};
        {failed,Server,A,B} -> {failed,A,B}
    after 3000 -> error(transfer_timeout)
    end,
    gen_tcp:close(L),
    Result.

input(S,N) ->
    receive
        {tcp,S,<<"hello">>} -> data;
        {tcp,S,_} -> unexpected;
        {tcp_closed,S} -> closed;
        {tcp_error,S,_} -> failed
    after 0 ->
        case N of
            0 -> absent;
            _ -> erlang:port_info(S, connected), input(S,N-1)
        end
    end.
