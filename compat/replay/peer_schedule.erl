%% I6 I7 I11 I13. Synthetic input at an ordinary BEAM mailbox. No sockets.
-module(peer_schedule).
-export([direct/0, poll/0, strict/0, callbacks/0, unfiltered/0]).

direct() -> handover(direct).
poll() -> handover(poll).

%% Negative control. Assuming that a transfer must win is unsound.
strict() ->
    case direct() of
        {ok,data,closed} -> ok;
        {failed,data,closed} -> error(peer_already_closed)
    end.

handover(Mode) ->
    1 = erlang:monotonic_time(millisecond),
    Parent = self(),
    Old = spawn_link(fun() -> server(Parent, Mode) end),
    Old ! {tcp,<<"hello">>},
    erlang:send_after(2, Old, go, [{abs,true}]),
    erlang:send_after(3, Parent, eof, [{abs,true}]),
    %% With steps 1,1 the transfer runs before EOF. With step 2 both
    %% alarms are posted before another turn, so EOF precedes any request.
    route(Old, open).

server(Parent, Mode) ->
    receive go -> ok end,
    case Mode of
        direct -> ok;
        poll ->
            Parent ! {connected,self()},
            receive {owner,_} -> ok end
    end,
    Parent ! {transfer,self()},
    receive
        moved ->
            receive {tcp,_} = Data -> Parent ! Data after 0 -> error(no_data) end,
            empty(),
            Parent ! forwarded;
        refused ->
            A = input(),
            B = input(),
            empty(),
            Parent ! {failed,A,B}
    end.

route(Old, State) ->
    receive
        {connected,Old} ->
            Old ! {owner,State},
            route(Old, State);
        {transfer,Old} when State =:= open ->
            Old ! moved,
            receive forwarded -> ok end,
            receive eof -> self() ! tcp_closed end,
            A = input(),
            B = input(),
            empty(),
            {ok,A,B};
        eof when State =:= open ->
            Old ! tcp_closed,
            route(Old, closed);
        {transfer,Old} when State =:= closed ->
            Old ! refused,
            receive {failed,_,_} = Result -> empty(), Result end
    end.

input() ->
    receive
        {tcp,<<"hello">>} -> data;
        tcp_closed -> closed;
        _ -> error(unexpected_input)
    after 0 -> error(missing_input)
    end.

empty() -> receive _ -> error(extra_input) after 0 -> ok end.

%% Two outstanding close notifications for the same modeled endpoint.
%% Wait for both senders to end before examining the mailbox. Each send
%% precedes its own DOWN but the inter-sender order is a schedule choice.
callbacks() ->
    {Old,Current} = arrivals(),
    receive {close,Current} -> ok after 0 -> error(missing_current) end,
    receive {close,Old} -> ok after 0 -> error(missing_old) end,
    empty().

%% Drop the reference check on purpose. Retain both outcomes and the
%% complete trace of the failing schedule in the companion runner.
unfiltered() ->
    {Old,Current} = arrivals(),
    receive
        {close,Old} -> error(stale_close);
        {close,Current} ->
            receive {close,Old} -> empty() after 0 -> error(missing_old) end
    after 0 -> error(missing_current)
    end.

arrivals() ->
    Parent = self(),
    Old = make_ref(),
    Current = make_ref(),
    A = spawn_monitor(fun() -> deliver(Parent, Old) end),
    B = spawn_monitor(fun() -> deliver(Parent, Current) end),
    element(1, A) ! start,
    element(1, B) ! start,
    down(A),
    down(B),
    {Old,Current}.

deliver(Parent, Ref) ->
    receive start -> ok end,
    burn(150),
    Parent ! {close,Ref}.

burn(0) -> ok;
burn(N) -> burn(N-1).

down({Pid,M}) ->
    receive
        {'DOWN',M,process,Pid,normal} -> ok;
        {'DOWN',M,process,Pid,_} -> error(callback_failed)
    end.
