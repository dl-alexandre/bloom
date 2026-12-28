%% Compile the receiver on the older release. It contains no record syntax.
-module(record_receiver).
-export([start/0,deliver/1]).

deliver(X) -> record_sink ! {spawned,X}.

start() ->
    process_flag(trap_exit,true),
    register(record_sink,self()),
    io:format("ready~n",[]),
    loop().

loop() ->
    receive
        {arm,P,monitor} -> monitor(process,P), P ! {ready,self()};
        {arm,P,_} -> P ! {ready,self()};
        {'EXIT',_,R} -> note({exit,R});
        {'DOWN',_,process,_,R} -> note({down,R});
        X -> note({got,X})
    end,
    loop().

note(X) -> io:format("~0p~n",[X]).
