%% Calls whose answers once differed from OTP's. Prints one line for each call: what it is about, the arguments, the answer.
%% run.py runs this on OTP and on this project's VM and compares.
-module(regressions).
-export([start/0]).

start() ->
    segments(), characters(), update_element(), angles(), curves(), keys(), ordered_selection(), table_continuations(), hashes(), iterators(), sizes(), costs(), limits(), asked(), shared_keys(), posix_bounds(), literal_subject(), writers(), ok.

say(About, Arguments, F) ->
    Answer = try {ok, F()} catch Class:Reason:Stack -> {Class, reason(Reason), about(Stack)} end,
    erlang:display({About, Arguments, Answer}).

%% ---- addresses of other nodes and growing binaries in one process, across collections

writers() ->
    [say(writers, {Binaries, Addresses}, fun() -> collected(Binaries, Addresses) end)
     || {Binaries, Addresses} <- [{1, 1}, {8, 5}, {12, 7}]].

%% A process of its own, so large that it collects only when asked to.
collected(Binaries, Addresses) ->
    {Child, Monitor} = spawn_opt(fun() -> exit({kept, keep(Binaries, Addresses)}) end,
        [monitor, {min_heap_size, 1000000}, {min_bin_vheap_size, 1000000}]),
    receive {'DOWN', Monitor, process, Child, Reason} -> Reason end.

keep(Binaries, Addresses) ->
    Others = [address(I) || I <- lists:seq(1, Addresses)],
    Grown = [grown(300 + I, <<>>) || I <- lists:seq(1, Binaries)],
    put(kept, {Others, Grown}),
    true = erlang:garbage_collect(),
    %% Nothing has grown since, so this one may give back room.
    true = erlang:garbage_collect(),
    {Others, Grown} = get(kept),
    Longer = [<<B/binary, (binary:copy(<<2>>, 1000))/binary>> || B <- Grown],
    true = erlang:garbage_collect(),
    true = lists:all(fun(B) -> B =:= binary:copy(<<1>>, byte_size(B)) end, Grown),
    true = lists:all(fun({B, L}) -> L =:= <<B/binary, (binary:copy(<<2>>, 1000))/binary>> end, lists:zip(Grown, Longer)),
    {[node(Other) || Other <- Others], [byte_size(B) || B <- Grown], [byte_size(L) || L <- Longer]}.

grown(0, B) -> B;
grown(N, B) -> grown(N - 1, <<B/binary, 1>>).

%% A pid, a port or a reference of a node that nothing is connected to.
address(I) ->
    Name = case I rem 2 of 0 -> <<"other@127.0.0.1">>; 1 -> <<"remote@127.0.0.1">> end,
    Node = <<119, (byte_size(Name)), Name/binary>>,
    binary_to_term(case I rem 3 of
        0 -> <<131, 90, 1:16, Node/binary, I:32, I:32>>;
        1 -> <<131, 88, Node/binary, I:32, 0:32, I:32>>;
        2 -> <<131, 89, Node/binary, I:32, I:32>>
    end).

%% Without the map, whose keys each system shows in its own order.
reason({badmap, _}) -> badmap;
reason(Reason) -> Reason.

about([{M, F, A, Info} | _]) -> {M, F, if is_list(A) -> length(A); true -> A end, lists:keyfind(error_info, 1, Info)};
about(Other) -> Other.

%% The compiler must not know what this returns. For one, it takes `maps:to_list([0 | Map])` for a call that always fails and leaves
%% out what is done with the result.
hidden(X) -> put(hidden, X), get(hidden).

%% ---- a binary with more than one bad segment: which one the error names

segments() ->
    Two = [a, 1.5, <<1, 2:4>>, 7, -1, 1 bsl 70, 16#d800, 1.0e300],
    [say(segments, {Text, A, B, C}, fun() -> F(A, B, C) end)
     || {Text, F} <- constructions(), A <- Two, B <- Two, C <- [7, x, <<1:3>>]].

constructions() ->
    [{"A,0:0/float", fun(A, _, _) -> <<A, 0:0/float>> end},
     {"A,B:C/float", fun(A, B, C) -> <<A, B:C/float>> end},
     {"A:16,B:C", fun(A, B, C) -> <<A:16, B:C>> end},
     {"A:C,B:B", fun(A, B, C) -> <<A:C, B:B>> end},
     {"A/binary,B:8", fun(A, B, _) -> <<A/binary, B:8>> end},
     {"A:8,B/binary", fun(A, B, _) -> <<A:8, B/binary>> end},
     {"A:8,B/utf8", fun(A, B, _) -> <<A:8, B/utf8>> end},
     {"A/utf16,B/utf8", fun(A, B, _) -> <<A/utf16, B/utf8>> end},
     {"A/utf16,B/utf32", fun(A, B, _) -> <<A/utf16, B/utf32>> end},
     {"A/utf16,B:8", fun(A, B, _) -> <<A/utf16, B:8>> end},
     {"A:8,B/binary,C/binary", fun(A, B, C) -> <<A:8, B/binary, C/binary>> end},
     {"A/binary,B/binary,C", fun(A, B, C) -> <<A/binary, B/binary, C>> end},
     {"A:32/float,B:2/binary", fun(A, B, _) -> <<A:32/float, B:2/binary>> end},
     {"A:3/binary,B:C/binary", fun(A, B, C) -> <<A:3/binary, B:C/binary>> end},
     {"A:16/float,B:8,C:1/binary", fun(A, B, C) -> <<A:16/float, B:8, C:1/binary>> end},
     %% OTP 29 builds small neighbours of these from the last to the first.
     {"A:8/little,B:7/little", fun(A, B, _) -> <<A:8/little, B:7/little>> end},
     {"A:7/little,B:8/little", fun(A, B, _) -> <<A:7/little, B:8/little>> end},
     {"A:32/little,B:32/little", fun(A, B, _) -> <<A:32/little, B:32/little>> end},
     {"A:32/little,B:33/little", fun(A, B, _) -> <<A:32/little, B:33/little>> end},
     {"A:16/little,B:16/little,C:8/little", fun(A, B, C) -> <<A:16/little, B:16/little, C:8/little>> end},
     {"A:16/little,B:4/little,C:8/little", fun(A, B, C) -> <<A:16/little, B:4/little, C:8/little>> end},
     {"A:16/little,9,B:16/little,C:8/little", fun(A, B, C) -> <<A:16/little, 9, B:16/little, C:8/little>> end},
     {"A:16/little,1:4/little,B:8/little", fun(A, B, _) -> <<A:16/little, 1:4/little, B:8/little>> end},
     {"A:16/little,B:16", fun(A, B, _) -> <<A:16/little, B:16>> end}].

%% ---- characters that are cut short or wrong, over the ends of the parts of a list

characters() ->
    Bytes = [0, $a, 127, 128, 160, 191, 192, 194, 195, 224, 226, 237, 240, 244, 245, 255],
    Lists = [[<<226>>, <<128>>, 0], <<192>>, [<<192>>], [[<<226, 130>>], [172 | <<226>>]], [<<226>>, [<<130>>, [<<172>>]]], [<<240>>, <<159>>, <<152>>],
        [<<240, 159>>, [<<152>>], <<128, $z>>], [<<226>>, <<$a>>], [<<226>>, []], [<<226>>, 300], [<<226>>, x], [$a, <<255>>, $b, [$c]], [$a, [<<195>>, $b] | <<$c>>]]
        ++ [[<<A>>, <<B>>] || A <- Bytes, B <- Bytes] ++ [<<A, B>> || A <- Bytes, B <- Bytes]
        ++ [[<<A>>, <<B>>, C, <<"z">>] || A <- [192, 195, 226, 240, 245], B <- [$a, 128, 191, 192], C <- [0, 128, 300, [], x]],
    [say(characters, {F, L, Encoding}, fun() -> unicode:F(L, Encoding) end)
     || L <- Lists, F <- [characters_to_list, characters_to_binary], Encoding <- [utf8, latin1, utf16, {utf32, little}]].

%% ---- ets:update_element/3 with a position that cannot be

update_element() ->
    Changes = [{0, x}, {1, x}, {2, x}, {3, x}, {-1, x}, {a, x}, {1 bsl 70, x}, [], [{0, x}], [{2, x}, {0, x}], [{2, x}, {9, x}], [{2, x}, {1, x}], [{2, x} | y], [x], x],
    [begin
         T = ets:new(t, [Type]),
         ets:insert(T, {key, 1}),
         say(update_element, {Type, Key, Change}, fun() -> {ets:update_element(T, Key, Change), ets:tab2list(T)} end)
     end || Type <- [set, ordered_set, bag], Key <- [key, absent], Change <- Changes].

%% ---- math:atan2/2, to the last bit

angles() ->
    Numbers = [0.0, -0.0, 1.0, -1.0, 0.1, 3.3, 1.0e-300, 5.0e-324, 1.0e300, -1.7976931348623157e308, 7, -31, 1 bsl 70, a],
    Pairs = [{Y, X} || Y <- lists:seq(1, 31), X <- lists:seq(-31, 31)] ++ [{Y, X} || Y <- Numbers, X <- Numbers]
        ++ [{math:sqrt(N) - 20, math:sqrt(N * 7) / 3 - 10} || N <- lists:seq(1, 1000)],
    [say(angle, {bits(Y), bits(X)}, fun() -> bits(math:atan2(Y, X)) end) || {Y, X} <- Pairs].

%% ---- the rest of math, to the last bit as well, and what is no number or too large for one

curves() ->
    Numbers = [0.0, -0.0, 0.5, -0.5, 1.0, -1.0, 2.0, 1.0e-300, 5.0e-324, 1.0e17, 1.0e300, -1.7976931348623157e308, 709.0, 710.0, -745.2, 7, -31, 1 bsl 70, 1 bsl 1100, -(1 bsl 1100), a]
        ++ [math:sqrt(N) / 7 - 3 || N <- lists:seq(1, 1500, 3)] ++ [N / 1024 || N <- lists:seq(-1024, 1024, 32)],
    [say(curve, {F, bits(X)}, fun() -> bits(math:F(X)) end)
     || F <- [sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, asinh, acosh, atanh, exp, log, log2, log10, erf, erfc, sqrt, ceil, floor], X <- Numbers],
    [say(curve, {F, bits(X), bits(Y)}, fun() -> bits(math:F(X, Y)) end)
     || F <- [atan2, pow, fmod], X <- lists:sublist(Numbers, 40), Y <- lists:sublist(Numbers, 40)].

bits(X) when is_float(X) -> <<X/float>>;
bits(X) -> X.

%% ---- integers that no float can hold, as keys

keys() ->
    Big = [1 bsl 53, (1 bsl 59) - 1, 1 bsl 59, 1 bsl 60, 1 bsl 64, 1 bsl 1100],
    Whole = [S * (N + D) || N <- [0 | Big], D <- [-1, 0, 1, 2, 3], S <- [1, -1]],
    Floats = [F || N <- Whole, F <- [try float(N) catch error:_ -> 1.0e308 end]],
    [say(key, {F, K, bits(E)}, fun() -> lists:F(K, 1, [{x, 0}, {E, found}]) end)
     || {K, E} <- [{K, E} || K <- Whole, E <- lists:usort(Floats)] ++ [{K, E} || K <- lists:usort(Floats), E <- Whole] ++ [{K, E} || K <- Whole, E <- Whole],
        F <- [keyfind, keymember, keysearch], abs(K - E) =< 4096].

%% I13. OTP walks the keys of an ordered_set in table order even when every clause names a key.
ordered_selection() ->
    T = ets:new(t, [ordered_set, public, {write_concurrency, true}]),
    ets:insert(T, [{1,a}, {2,b}, {3,c}]),
    ets:insert(T, {1.0,d}),
    S = [{{K,'_'}, [], ['$_']} || K <- [2,1.0,3]],
    [say(key, {ordered,F,N}, fun() -> {ets:F(T,Pattern), pages(F, ets:F(T,Pattern,N))} end)
     || {F,Pattern} <- [{select,S}, {select_reverse,S}, {match,{'$1','$2'}}, {match_object,{'_','_'}}],
        N <- [1,2,3,4]],
    ets:delete(T).

pages(_, '$end_of_table') -> [];
pages(F, {Rows,Next}) -> [{Rows,Next =:= '$end_of_table'} | pages(F, ets:F(Next))].

%% I3, I13. OTP keeps a hash continuation on its original table, even if its name is reused.
table_continuations() ->
    [say(key, {continuation,K,Mode,Action}, fun() -> resume_table(K,Mode,Action) end)
     || K <- [set,bag,duplicate_bag,ordered_set], Mode <- [walk,buffer], Action <- [rename,delete]].

resume_table(K,Mode,Action) ->
    T = ets:new(rows, [named_table,K,public,{write_concurrency,true}]),
    Keys = lists:seq(1,16),
    ets:insert(T, [{J,old} || J <- Keys]),
    ets:safe_fixtable(T, true),
    S = case Mode of
        walk -> [{'_',[],['$_']}];
        buffer -> [{{J,'_'},[],['$_']} || J <- [2,1,3]]
    end,
    {_,C} = ets:select(T, S, 1),
    case Action of rename -> ets:rename(T, moved); delete -> ets:delete(T) end,
    ets:new(rows, [named_table,K,public,{write_concurrency,true}]),
    ets:insert(rows, [{J,new} || J <- Keys]),
    try ets:select(C) of
        {[{_,Tag}],_} -> Tag
    catch error:badarg -> badarg
    after
        ets:delete(rows),
        case Action of rename -> ets:delete(moved); delete -> ok end
    end.

%% ---- hashes of maps

hashes() ->
    Keys = [1, 2, 1.0, 0.0, -0.0, a, b, "text", <<"binary">>, <<1:3>>, {1, 2}, [], [x], 1 bsl 64, -(1 bsl 64), #{}, #{a => 1}],
    Maps = [maps:from_list([{K, V} || K <- lists:sublist(Keys, From, Count)]) || From <- lists:seq(1, 17), Count <- lists:seq(0, 17), V <- [0, a, #{b => 1.5}]]
        ++ [maps:from_list([{{I, N}, I} || I <- lists:seq(1, N)]) || N <- [31, 32, 33, 34, 64, 100, 1000]],
    [say(hash, N, fun() -> {erlang:phash2(M), erlang:phash2([M], 1 bsl 32), erlang:phash2(M, 1000)} end) || {N, M} <- lists:zip(lists:seq(1, length(Maps)), Maps)].

%% ---- iterators that maps:iterator/1 did not make

iterators() ->
    Paths = [0, 1, 2, 3, 4, 31, 32, 33, (1 bsl 59) - 1, 1 bsl 59, 1 bsl 64, 1 bsl 200, -1, -(1 bsl 59), -(1 bsl 59) - 1, -(1 bsl 70), a, 1.0, [], [1], [2, 1], [absent], [1 | x]],
    [iterator(N, P, fun lists:sort/1) || N <- [0, 1, 3, 32], P <- Paths],
    %% In a larger map which keys a path leaves out depends on the order of the keys, which is each system's own.
    [iterator(N, P, fun lists:sort/1) || N <- [33, 100, 1000], P <- [0, 1 bsl 64, -(1 bsl 59), -(1 bsl 59) - 1, -(1 bsl 70), a, 1.0, [], [1], [2, 1], [absent], [1 | x]]],
    [iterator(1000, P, fun(L) -> L =/= [] andalso length(lists:usort(L)) =:= length(L) end) || P <- lists:seq(1, 9)],
    %% And going on from where maps:next/1 stopped is the same as going on with what it returned.
    [begin
         M = maps:from_list([{I, I} || I <- lists:seq(1, N)]),
         say(iterator, {steps, N}, fun() -> steps(maps:next(maps:iterator(M)), N) end)
     end || N <- [33, 100, 1000]].

iterator(N, P, Show) ->
    I = hidden([P | maps:from_list([{K, K} || K <- lists:seq(1, N)])]),
    say(iterator, {to_list, N, P}, fun() -> Show(maps:to_list(I)) end),
    say(iterator, {fold, N, P}, fun() -> Show(maps:fold(fun(K, V, A) -> [{K, V} | A] end, [], I)) end),
    say(iterator, {valid, N, P}, fun() -> maps:is_iterator_valid(I) end).

steps(none, 0) -> done;
steps({_, _, I}, Left) ->
    %% The rest as a list has to have as many as are left.
    Left = 1 + length(rest(I)),
    steps(maps:next(I), Left - 1).

rest(I) -> maps:to_list(hidden(I)).

%% ---- sizes of more than 64 bits, which the compiler writes into the code

sizes() ->
    [say(sizes, {N, byte_size(B)}, fun() -> long(N, B) end) || N <- lists:seq(1, 7), B <- [<<>>, <<7>>, <<7, 8:64>>, <<1:7>>, <<7:80>>]].

long(1, <<X, _:(1 bsl 64)>>) -> X;
long(2, <<X, _:(1 bsl 64), _/binary>>) -> X;
long(3, <<X, _:(1 bsl 64), _/bits>>) -> X;
long(4, <<_:(1 bsl 64 - 1), X/bits>>) -> X;
long(5, <<X, Y:(1 bsl 64)/unit:8, _/bits>>) -> {X, Y};
long(6, <<X:4, Y:(1 bsl 90)/bits>>) -> {X, Y};
long(7, <<X, _:(1 bsl 200)/binary>>) -> X;
long(_, <<X:3, Rest/bits>>) -> {short, X, Rest};
long(_, _) -> none.

%% ---- what a call costs for which this project's VM stops and asks the system, next to a call like it that needs nobody

costs() ->
    X = hidden(1.0),
    Pairs = [{atan2, fun() -> math:atan2(X, X) end, fun() -> math:fmod(X, X) end}, {clock, fun() -> erlang:monotonic_time() end, fun() -> erlang:get() end}],
    %% Once before it counts, since the first call may load a module.
    [say(costs, {Name, N}, fun() -> cost(F, N), cost(Like, N), cost(F, N) - cost(Like, N) end) || {Name, F, Like} <- Pairs, N <- [1, 2, 10, 1000]],
    say(costs, started_with, fun() -> {_, M} = spawn_monitor(math, atan2, [X, X]), receive {'DOWN', M, _, _, Why} -> Why end end).

cost(F, N) ->
    Me = self(),
    spawn(fun() -> Before = spent(), many(F, N), Me ! {cost, spent() - Before} end),
    receive {cost, Reductions} -> Reductions end.

many(_, 0) -> ok;
many(F, N) -> F(), many(F, N - 1).

spent() -> element(2, process_info(self(), reductions)).

%% ---- the largest integers

%% How long the answer is, and what is left of it: nobody wants to see it.
%% OTP rounds the scaled fractional part, including a carry into the integer.
decimal_places() ->
    [say(limits, {fixed, X, Opts}, fun() ->
         F = hidden(X),
         {float_to_list(F, Opts), float_to_binary(F, Opts)}
     end) || N <- [0.0,0.005,0.015,0.045,0.145,0.999,1.005,1.115,2.675,10.235,
                   0.032,0.069,0.405,9.5,9007199254740991.0,1.0e16],
             X <- [N,-N], D <- [0,2,16,17,18,19], C <- [[],[compact]], Opts <- [[{decimals,D}|C]]].

limits() ->
    decimal_places(),
    Most = 1 bsl 22 - 64,
    X = hidden(1 bsl (Most - 1)), Y = hidden(1 bsl (Most div 2)), All = hidden(X bor (X - 1)),
    Short = fun(Do) -> fun() -> case Do() of I when is_integer(I) -> {byte_size(binary:encode_unsigned(abs(I))), I < 0, I rem 1000003}; Other -> Other end end end,
    %% Not `band` and `bxor` of negative ones: at the limit OTP answers some of these with [].
    [say(limits, Name, Short(Do)) || {Name, Do} <- [
        {shift, fun() -> hidden(1) bsl (Most - 1) end}, {shift_one_more, fun() -> hidden(1) bsl Most end}, {shift_far, fun() -> hidden(1) bsl (1 bsl 40) end}, {shift_down, fun() -> X bsr (Most - 1) end},
        {plus, fun() -> All + 1 end}, {plus_none, fun() -> All + 0 end}, {minus, fun() -> -All - 1 end}, {twice, fun() -> X * 2 end}, {minus_twice, fun() -> X * -2 end}, {square, fun() -> Y * Y end}, {less, fun() -> Y * (Y bsr 1) end},
        {bnot_all, fun() -> bnot All end}, {all_or, fun() -> All bor 1 end}]],
    [say(limits, {segment, Bits}, fun() -> matched(Bits, hidden(<<255, 0:(1 bsl 23)>>)) end) || Bits <- [Most - 1, Most, Most + 1, Most + 64, 1 bsl 23]],
    [say(limits, {zeros, Bits}, fun() -> matched(Bits, hidden(<<0:(1 bsl 23), 7>>)) end) || Bits <- [Most, Most + 64, 1 bsl 23]],
    [say(limits, {external, N}, fun() -> case binary_to_term(<<131, 111, N:32, 0, 255:(N * 8)/little>>) of I -> I end end) || N <- [100, Most div 8, Most div 8 + 1, Most div 8 + 8]],
    say(limits, max_integer, fun() -> try erlang:system_info(max_integer) of I -> {I =:= All, I + 0 =:= I} catch _:_ -> none end end).

matched(Bits, B) -> case B of <<X:Bits, _/bits>> -> {X rem 1000003, X =:= 0}; _ -> no end.

%% ---- what programs such as Elixir ask of the system when they begin

asked() ->
    [say(asked, What, fun() -> erlang:system_info(What) end) || What <- [endian, smp_support, threads, port_tasks, kernel_poll, eager_check_io, cpu_quota, debug_compiled,
        ets_always_compress, lock_checking, lock_counting, io_thread, break_ignored, decentralized_counter_groups_map, multi_scheduling_blockers, unknown_to_all]],
    %% These say how many there are, which each system may decide.
    [say(asked, What, fun() -> is_integer(erlang:system_info(What)) end) || What <- [schedulers_active, schedulers_total, run_queues]],
    say(asked, schedulers_state, fun() -> {A, B, C} = erlang:system_info(schedulers_state), A >= B andalso B >= C end),
    [say(asked, What, fun() -> [{Kind, is_integer(A), is_integer(B)} || {Kind, A, B} <- erlang:system_info(What)] end) || What <- [scheduling_statistics, total_scheduling_statistics]],
    [say(asked, {module, What}, fun() -> erlang:get_module_info(?MODULE, What) end) || What <- [module, native_addresses, nifs, nothing_like_that]],
    %% Their order is not laid down.
    say(asked, {module, exports}, fun() -> lists:sort(erlang:get_module_info(?MODULE, exports)) end),
    [say(asked, {function, What}, fun() -> erlang:fun_info(fun lists:seq/2, What) end) || What <- [module, name, arity, env, type, refc, index, uniq, new_uniq, new_index, pid, nothing_like_that]],
    {P, M} = spawn_monitor(fun() -> ok end), receive {'DOWN', M, _, _, _} -> ok end,
    [say(asked, {is_system_process, Name}, fun() -> erts_internal:is_system_process(X) end) || {Name, X} <- [{ended, P}, {self, self()}, {atom, init}, {number, 1}]],
    [say(asked, {is_process_executing_dirty, Name}, fun() -> erts_internal:is_process_executing_dirty(X) end) || {Name, X} <- [{ended, P}, {atom, init}]].

%% When sorting these keys, each inner pair is equal but stored separately.
%% A listed comparison must not sort both subtrees again at each level.
nested_keys(0) -> {#{}, #{}};
nested_keys(N) ->
    {X, Y} = nested_keys(N - 1),
    K = {X, 1},
    L = {Y, 2},
    {#{K => a, L => b}, maps:put(K, a, #{L => b})}.

deep(0, X) -> X;
deep(N, X) -> deep(N - 1, {X}).

nested_order(N) ->
    {X, Y} = nested_keys(N),
    A = deep(24, X),
    B = deep(24, Y),
    {A < B, B < A, A =:= B, {A, 0} < {B, 1}, {B, 1} < {A, 0}}.

shared_keys() ->
    [say(shared_keys, N, fun() -> nested_order(N) end) || N <- [1, 22, 40]].

posix_bounds() ->
    Min = -(1 bsl 63), Max = (1 bsl 63) - 1,
    [say(posix_time, N, fun() -> erlang:posixtime_to_universaltime(N) end)
     || N <- [Min-1, Min, Min+1, Min+33*86400, -94454140801,
              -62319888000, -62167305600, -62162121600, -62162035200,
              -86401, -86400, -1, 0,
              67767976233532800, Max-1, Max, Max+1]].

literal_subject() ->
    {ok, P} = re:compile(<<"abc">>),
    say(literal_subject, 3, fun() -> after_match(<<"ab">>, P) end).

after_match(B, P) ->
    S = <<B/binary, $c>>,
    Before = binary:referenced_byte_size(S),
    match = re:run(S, P, [{capture, none}]),
    {Before, binary:referenced_byte_size(S)}.
