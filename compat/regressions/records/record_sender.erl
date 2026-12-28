%% Run on OTP 29 or Bloom. Start the receiver on a separate node first.
-module(record_sender).
-export([run/1]).
-record #thing{z=23,a=blue}.

run(Node) ->
    [probe(Node,K) || K <- [single,list,exit,monitor,spawn]].

probe(Node,K) ->
    pong = net_adm:ping(Node),
    true = monitor_node(Node,true),
    S = self(),
    {P,M} = spawn_monitor(fun() -> one(S,Node,K) end),
    Answer = receive
                 {P,X} -> X;
                 {'DOWN',M,process,P,Why} -> {died,Why}
             after 3500 -> timeout
             end,
    demonitor(M,[flush]),
    D = receive {nodedown,Node} -> down after 500 -> up end,
    monitor_node(Node,false),
    {K,Answer,D,lists:member(Node,nodes())}.

one(S,Node,K) ->
    {record_sink,Node} ! {arm,self(),K},
    receive
        {ready,To} ->
            R = #thing{},
            case K of
                monitor -> S ! {self(),ok}, exit(R);
                _ ->
                    Res = try
                              case K of
                                  single -> R = (To ! R), ok;
                                  list -> erlang:send(To,[1,R,2],[]);
                                  exit -> exit(To,R);
                                  spawn -> is_pid(spawn(Node,record_receiver,deliver,[R]))
                              end
                          catch C:E -> {C,E}
                          end,
                    S ! {self(),Res}
            end
    after 2500 -> S ! {self(),nopeer}
    end.
