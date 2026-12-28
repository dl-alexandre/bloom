%% 1,000 versions of a module, loaded and purged one after the other: what literals take stays where it is. Prints the
%% bytes at the start, the middle and the end; run.py holds them against what OTP takes.
-module(storage_modules).
-export([versions/1, start/1]).

-define(N, 1000).

%% Compiles the versions, before anything is measured and not by the VM that is.
versions([Dir]) ->
    lists:foreach(fun(I) -> ok = file:write_file(file(Dir, I), version(I)) end, lists:seq(0, ?N)),
    halt().

file(Dir, I) -> filename:join(Dir, "versioned" ++ integer_to_list(I)).

%% A module whose constant differs from version to version, and in size, too.
version(I) ->
    Value = {I, binary:copy(<<(I rem 256)>>, 16000 + I * 37 rem 4000), lists:seq(I, I + 100)},
    Forms = [{attribute, 1, module, versioned}, {attribute, 1, export, [{value, 0}]},
             {function, 1, value, 0, [{clause, 1, [], [], [erl_parse:abstract(Value)]}]}],
    {ok, versioned, Binary} = compile:forms(Forms, [deterministic]),
    Binary.

start(Dir) ->
    Load = fun(I) ->
        {ok, Binary} = file:read_file(file(Dir, I)),
        _ = code:purge(versioned),
        {module, versioned} = code:load_binary(versioned, "versioned.erl", Binary),
        _ = code:purge(versioned),
        {I, _, _} = versioned:value()
    end,
    Load(0),
    report(0),
    lists:foreach(Load, lists:seq(1, ?N div 2)),
    report(?N div 2),
    lists:foreach(Load, lists:seq(?N div 2 + 1, ?N)),
    report(?N),
    io:format("done~n").

report(I) ->
    timer:sleep(200),
    io:format("bytes modules ~p ~p~n", [I, literal_bytes()]).

literal_bytes() ->
    lists:sum([Size || {instance, _, Carriers} <- erlang:system_info({allocator_sizes, literal_alloc}),
                       {_, Carrier} <- Carriers, {blocks, Blocks} <- Carrier,
                       {_, Types} <- Blocks, {size, Size, _, _} <- Types]).
