%% I1 I7 I8 I9 I13. Only the host chooses the order of scheduler visits.
-module(multi_probe).
-export([rebind/0, migrate/1, race/0, progress/0, worker/3, timers/0, delay/3, failure/0, external/0]).

race() ->
    2 = erlang:system_info(schedulers),
    2 = erlang:system_info(schedulers_online),
    start(1, 32),
    start(2, 32),
    A = receive {done, I} -> I end,
    B = receive {done, J} -> J end,
    {A, B}.

start(K, N) ->
    erlang:spawn_opt(?MODULE, worker, [self(), K, N], [{scheduler,K}]).

worker(Parent, K, N) ->
    K = erlang:system_info(scheduler_id),
    %% All queues must drain before either timeout fires. Both workers
    %% therefore begin the same countdown at the same clock reading.
    receive after 1 -> ok end,
    burn(N),
    K = erlang:system_info(scheduler_id),
    Parent ! {done,K}.

burn(0) -> ok;
burn(N) -> burn(N-1).

rebind() ->
    Pid = erlang:spawn_opt(?MODULE, migrate, [self()], [{scheduler,1}]),
    receive {migrated,Pid} -> ok end.

migrate(Parent) ->
    1 = erlang:system_info(scheduler_id),
    1 = process_flag(scheduler, 2),
    erlang:yield(),
    2 = erlang:system_info(scheduler_id),
    2 = process_flag(scheduler, 0),
    Parent ! {migrated,self()}.

progress() ->
    4 = erlang:system_info(schedulers),
    [start(K, 400) || K <- [1,2,3,4]],
    [receive {done,K} -> ok end || K <- [1,2,3,4]],
    ok.

timers() ->
    %% Scheduler two owns the earlier deadline. The parent may migrate.
    erlang:spawn_opt(?MODULE, delay, [self(),1,8], [{scheduler,1}]),
    erlang:spawn_opt(?MODULE, delay, [self(),2,2], [{scheduler,2}]),
    receive {2,4} -> 4 = erlang:monotonic_time(millisecond);
            Other -> error({early,Other}) end,
    receive {1,10} -> 10 = erlang:monotonic_time(millisecond) end,
    ok.

delay(Parent, K, Ms) ->
    K = erlang:system_info(scheduler_id),
    receive after Ms -> ok end,
    Parent ! {K,erlang:monotonic_time(millisecond)}.

failure() -> error({replayed,race()}).

%% Enumerating a directory is outside the closed module input set.
external() -> code:all_available().
