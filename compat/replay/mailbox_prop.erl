%% I6, I7, I13. The driver supplies a literal plan. Return observations
%% only. No expected results, sorting or mailbox model in the guest.
-module(mailbox_prop).
-export([run/0]).

run() ->
    Parent = self(),
    Start = fun() -> spawn_link(fun() -> worker(Parent) end) end,
    Workers = {Start(),Start(),Start()},
    Rows = steps(?PLAN, Workers),
    [P ! stop || P <- tuple_to_list(Workers)],
    Rows.

worker(Parent) ->
    receive
        {post,M} -> Parent ! M, worker(Parent);
        sync -> Parent ! {done,self()}, worker(Parent);
        {wake,{S,T,I}} ->
            %% In closed mode both sleeps require the receiver to block.
            %% Wake it first with a nonmatch, then with a match.
            receive after 1 -> Parent ! {S,T,I} end,
            receive after 1 -> Parent ! {S,0,I} end,
            worker(Parent);
        stop -> ok
    end.

steps([], _) -> [drain()];
steps([Op|Rest], Workers) ->
    Row = observe(Op, Workers),
    [Row|steps(Rest, Workers)].

observe({batch,Messages}, Workers) ->
    [element(S,Workers) ! {post,M} || {S,_,_}=M <- Messages],
    %% All three send independently. Each marker follows its sender's
    %% messages. No order is imposed on messages from different senders.
    Ps = tuple_to_list(Workers),
    [P ! sync || P <- Ps],
    [receive {done,P} -> ok end || P <- Ps],
    {messages,Queue} = process_info(self(), messages),
    Queue;
observe({wake,S,T,I}, Workers) ->
    element(S,Workers) ! {wake,{S,T,I}},
    receive {S,0,I}=M -> [M] end;
observe({miss}, _) ->
    receive {_,0,_}=M -> [M] after 1 -> [] end;
observe({tag,T}, _) ->
    receive {_,T,_}=M -> [M] after 0 -> [] end;
observe({sender,S}, _) ->
    receive {S,_,_}=M -> [M] after 0 -> [] end;
observe({either,A,B}, _) ->
    receive
        {_,A,_}=M -> [M];
        {_,B,_}=M -> [M]
    after 0 -> []
    end;
observe({any}, _) ->
    receive M -> [M] after 0 -> [] end.

drain() ->
    receive M -> [M|drain()] after 0 -> [] end.
