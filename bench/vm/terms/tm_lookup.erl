%% Compile with erlc +deterministic. Run the same beam on alternating VMs.
-module(tm_lookup).
-export([start/0]).

start() ->
    Ns = lists:seq(1,32),
    Sets = [{atom,[list_to_atom("key" ++ integer_to_list(I)) || I <- Ns]},
            {integer,Ns}, {binary,[<<I:64>> || I <- Ns]},
            {reference,[make_ref() || _ <- Ns]}],
    [measure(Type, N, lists:sublist(Keys,N)) || N <- Ns, {Type,Keys} <- Sets],
    ok.

measure(Type, N, Keys) ->
    Map = maps:from_list(lists:zip(Keys,lists:seq(1,N))),
    %% The search key need not be the very same heap object.
    Search = binary_to_term(term_to_binary(Keys)),
    Times = 60000 div N,
    Total = Times * N * (N+1) div 2,
    loop(1000,Search,Search,Map,0),
    Start = erlang:monotonic_time(nanosecond),
    Total = loop(Times,Search,Search,Map,0),
    End = erlang:monotonic_time(nanosecond),
    erlang:display({Type,N,Times*N,End-Start,Total}).

loop(0,_,_,_,Sum) -> Sum;
loop(T,[],All,M,Sum) -> loop(T-1,All,All,M,Sum);
loop(T,[Key|More],All,M,Sum) -> loop(T,More,All,M,Sum+map_get(Key,M)).
