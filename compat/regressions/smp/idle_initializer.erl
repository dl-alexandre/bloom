%% I9. Direct mode. No future timer or I/O can wake the host after load_binary.
-module(idle_initializer).
-export([start/0]).

start() ->
    {init_target,Bin,Path} = code:get_object_code(init_target),
    true = is_port(open_port({spawn_driver,"ram_file_drv"},[])),
    receive after 10 -> ok end,
    {module,init_target} = code:load_binary(init_target,Path,Bin),
    init_target:ready().
