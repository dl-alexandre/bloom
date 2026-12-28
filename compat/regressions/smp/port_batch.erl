%% Build port_batch.c as a driver and run with two schedulers.
-module(port_batch).
-export([start/0]).

start() ->
    ok = erl_ddll:load(".", "port_batch"),
    Open = fun() -> open_port({spawn_driver, "port_batch"}, [binary]) end,
    [port_close(Open()) || _ <- lists:seq(1, 16)],
    P = Open(),
    erlang:send_after(450, self(), deadline),
    true = port_command(P, <<1>>),
    receive
        {P, {data, <<"ok">>}} -> port_close(P);
        deadline -> error(stranded_completion)
    end.
