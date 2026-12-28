%% I9. halt makes the idle port runnable. No I/O or other timer will wake the host.
%% Run idle_port_halt.py. The final timer expires before halt queues the port.
-module(idle_port_halt).
-export([start/0]).

start() ->
    P = open_port({spawn_driver, "ram_file_drv"}, []),
    true = is_port(P),
    receive after 10 -> erlang:halt(3, []) end.
