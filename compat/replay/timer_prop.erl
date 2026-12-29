%% I6 I7 I13. Execute the supplied history without any expected answers.
-module(timer_prop).
-export([run/1]).

run(Ops) -> run(Ops, #{}).

run([], _) ->
    receive _ -> error(extra_message) after 0 -> [] end;
run([{Op, Id, N} | Tail], Refs) ->
    {Answer, Next} = step(Op, Id, N, Refs),
    Now = erlang:monotonic_time(millisecond),
    [{Now, Answer} | run(Tail, Next)].

step(send, I, N, R) ->
    keep(I, erlang:send_after(N, self(), {tick,I}), R);
step(start, I, N, R) ->
    keep(I, erlang:start_timer(N, self(), {tick,I}), R);
step(abs_send, I, N, R) ->
    At = erlang:monotonic_time(millisecond) + N,
    keep(I, erlang:send_after(At, self(), {tick,I}, [{abs,true}]), R);
step(abs_start, I, N, R) ->
    At = erlang:monotonic_time(millisecond) + N,
    keep(I, erlang:start_timer(At, self(), {tick,I}, [{abs,true}]), R);
step(read, I, _, R) -> {erlang:read_timer(map_get(I,R)), R};
step(cancel, I, _, R) -> {erlang:cancel_timer(map_get(I,R)), R};
step(silent, I, _, R) ->
    {erlang:cancel_timer(map_get(I,R), [{async,true},{info,false}]), R};
step(aread, I, _, R) ->
    Ref = map_get(I,R),
    ok = erlang:read_timer(Ref, [{async,true}]),
    receive {read_timer,Ref,V} -> {V,R} after 0 -> error(no_read_reply) end;
step(acancel, I, _, R) ->
    Ref = map_get(I,R),
    ok = erlang:cancel_timer(Ref, [{async,true}]),
    receive {cancel_timer,Ref,V} -> {V,R} after 0 -> error(no_cancel_reply) end;
step(wait, I, N, R) ->
    receive
        {tick,I} = M -> delivery(M,R);
        {timeout,_,{tick,I}} = M -> delivery(M,R)
    after N -> {miss,R}
    end;
step(take, _, N, R) ->
    receive M -> delivery(M,R) after N -> {miss,R} end;
step(sleep, _, N, R) ->
    receive after N -> {slept,R} end.

keep(I, Ref, R) when is_reference(Ref), not is_map_key(Ref,R) ->
    {armed, R#{I => Ref, Ref => I}}.

delivery({tick,I}, R) -> {{send,I},R};
delivery({timeout,Ref,{tick,I}}, R) ->
    Ref = map_get(I,R),
    {{start,I},R}.
