%% I13. Terms for the same imported pattern have independent lifetimes.
-module(imported_patterns).
-export([start/0]).

start() ->
    {ok, Exported} = re:compile(<<"abc">>, [export, caseless]),
    A = re:import(Exported),
    B = re:import(Exported),
    erlang:display({A =:= B, re:run(<<"ABC">>, A)}),
    erlang:garbage_collect(),
    erlang:display(re:run(<<"ABC">>, B)),
    fill(numbers(1010, [])),
    erlang:garbage_collect(),
    erlang:display({re:run(<<"ABC">>, B), re:run(<<"ABC">>, re:import(Exported))}),
    {ok, Other} = re:compile(<<"abc">>, [export]),
    erlang:display(re:run(<<"ABC">>, re:import(Other))),
    0.

%% Build the input in a compiled loop. The import calls alone can leave
%% every stretch of Erlang code below the machine code entry threshold.
numbers(0, Acc) -> Acc;
numbers(N, Acc) -> numbers(N-1, [1011-N|Acc]).

fill([]) -> ok;
fill([N|Rest]) ->
    Text = integer_to_binary(N),
    {ok, E} = re:compile(Text, [export]),
    {match, _} = re:run(Text, re:import(E)),
    fill(Rest).
