%% Calls built-in functions with values that are likely to matter, and prints what each call answered: its value, or
%% class, reason and the first entry of the stack trace. compare.py runs this on OTP and on the VM and compares.
%%
%% Which calls are made depends on nothing but this file. Every function takes a few seconds.
-module(calls).
-export([term/2, one/0, two/0, three/0, operators/0, text/0, terms/0, specifications/0]).

-define(MANY, 1500).

numbers() ->
    [0, 1, -1, 2, 3, 7, 8, 10, 16, 36, 37, 255, 256, 1000, (1 bsl 31) - 1, 1 bsl 32, (1 bsl 59) - 1, 1 bsl 59, -(1 bsl 59), -(1 bsl 59) - 1,
     (1 bsl 63) - 1, 1 bsl 63, -(1 bsl 63), (1 bsl 64) - 1, 1 bsl 64, -(1 bsl 64), 1000000000000000000000000000000, (1 bsl 200) + 17, -(1 bsl 200)]
    ++ floats().
floats() -> [0.0, -0.0, 0.1, 1.0, -1.5, 2.5, 3.0, 1.0e22, 123456789.125, 1.7976931348623157e308, 5.0e-324, 576460752303423488.0, -1.0e30, 1.0e-7].
atoms() -> [a, b, true, false, '', erlang, 'hello world', 'Aé', infinity, latin1, utf8, unicode, native, second, little].
tuples() -> [{}, {a}, {1, 2.0, <<>>}, {a, 1}, {b, 2}, {-1, 1}, {0, 2}, {1, -1}, {5, 0}, {a, {b, [c]}}, {erlang, abs}].
lists() ->
    [[], [1, 2, 3], "abc", [a | b], [[1, <<2>>] | <<3>>], [<<"a">>, "bc", [$d]], [{a, 1}, {b, 2.0}, {c}], [{a, 1} | x], [{1, a}, {1.0, b}, {2, c}], "12",
     "-17", "+5", "1.5e3", "1.0", "-0.0", "ff", "zz", "1e5", "9999999999999999999999", [16#20AC, $x], [16#D800], [256], [-1], [1.5], [<<1:1>>, <<5:3>>],
     [[], []], [a, b, a], lists:seq(1, 40), [16#10FFFF], [16#110000], [{a, 1}, {a, 2}], "é"].
binaries() ->
    [<<>>, <<"a">>, <<"abc">>, <<"123">>, <<"-45">>, <<"1.5">>, <<"1.0e10">>, <<"FF">>, <<1:1>>, <<5:3>>, <<"a", 1:4>>, <<0, 255, 128>>, <<"é€"/utf8>>, <<16#E2, 16#82>>,
     <<16#F0, 16#9F, 16#98>>, <<"abcabcabc">>, <<131, 97, 5>>, <<131, 100, 0, 1, $a>>, <<131, 109, 0, 0, 0, 9, 1>>, <<131, 107, 0, 2, 1, 2>>, <<130, 1>>,
     <<131, 104, 2, 97, 1, 70, 63, 248, 0, 0, 0, 0, 0, 0>>, <<131, 116, 0, 0, 0, 1, 97, 1, 97, 2>>, <<131, 97>>,
     binary:copy(<<"0123456789">>, 7)].
maps() -> [#{}, #{a => 1}, #{b => 2}, #{1 => 2, 1.0 => 3}, #{a => 3, "k" => v}, #{[] => {}}].
others() -> [fun erlang:abs/1, fun lists:reverse/1].
options() ->
    [[short], [{decimals, 0}], [{decimals, 3}], [{decimals, 253}], [{decimals, 254}], [{decimals, 6}, compact], [{scientific, 0}], [{scientific, 5}], [{scientific, 249}],
     [{scientific, 250}], [{decimals, -1}], [compact], [global], [trim], [trim_all, global], [{scope, {0, 2}}], [{scope, {2, -1}}, global], [safe], [used], [safe, used],
     [compressed], [{minor_version, 1}], [{minor_version, 2}], [{minor_version, 0}], [deterministic], [positive], [monotonic]].

values() -> numbers() ++ atoms() ++ tuples() ++ lists() ++ binaries() ++ maps() ++ others().

one() ->
    Functions = [{binary, F} || F <- [copy, decode_unsigned, encode_unsigned, first, last, list_to_bin, longest_common_prefix, longest_common_suffix]] ++
        [{erlang, F} || F <- ['+', '-', abs, adler32, atom_to_list, binary_to_float, binary_to_list, binary_to_term, bit_size, bitstring_to_list, 'bnot',
            byte_size, ceil, crc32, float, float_to_binary, float_to_list, floor, hd, integer_to_binary, integer_to_list, iolist_size, iolist_to_binary,
            is_atom, is_binary, is_bitstring, is_boolean, is_float, is_function, is_integer, is_list, is_map, is_number, is_pid, is_port, is_reference, is_tuple, length,
            list_to_atom, list_to_binary, list_to_bitstring, list_to_existing_atom, list_to_float, list_to_tuple, map_size, md5, 'not', round, size, term_to_binary,
            phash2, tl, trunc, tuple_size, tuple_to_list, fun_to_list, binary_to_atom, atom_to_binary, binary_to_integer, list_to_integer, binary_to_existing_atom, throw, exit, error,
            get, erase, system_time, nif_error, dt_put_tag, dt_prepend_vm_tag_data, dt_append_vm_tag_data, dt_spread_tag, dt_restore_tag]] ++
        [{maps, from_list}, {maps, keys}, {maps, values}, {unicode, bin_is_7bit}, {unicode, characters_to_list}, {unicode, characters_to_binary}, {erts_debug, flat_size}] ++
        [{math, F} || F <- [sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, asinh, acosh, atanh, exp, log, log2, log10, sqrt, ceil, floor]],
    [call(M, F, [A]) || {M, F} <- Functions, A <- values()],
    [call(M, F, []) || {M, F} <- [{erlang, dt_get_tag}, {erlang, dt_get_tag_data}, {file, native_name_encoding}]],
    ok.

two() ->
    Functions = [{binary, F} || F <- [at, copy, decode_unsigned, encode_unsigned, match, matches, part, split]] ++
        [{erlang, F} || F <- ['*', '++', '+', '--', '-', '/', '/=', '<', '=/=', '=:=', '=<', '==', '>', '>=', 'and', append_element, atom_to_binary, 'band', binary_part,
            binary_to_atom, binary_to_existing_atom, binary_to_term, 'bor', 'bsl', 'bsr', 'bxor', crc32, delete_element, 'div', element, float_to_binary, float_to_list, integer_to_binary,
            integer_to_list, is_function, is_map_key, is_record, make_tuple, map_get, max, min, 'or', 'rem', split_binary, term_to_binary, 'xor', binary_to_integer, list_to_integer, error,
            convert_time_unit]] ++
        [{lists, member}, {lists, reverse}, {maps, find}, {maps, from_keys}, {maps, get}, {maps, is_key}, {maps, merge}, {maps, remove}, {maps, take},
         {math, atan2}, {math, fmod}, {math, pow}, {unicode, characters_to_binary}, {unicode, characters_to_list}, {erts_internal, cmp_term}],
    each(Functions, fun(M, F, S) -> {A, S1} = pick(first(M, F), S), {B, S2} = pick(second(M, F), S1), {[A, B], S2} end),
    ok.

three() ->
    Functions = [{binary, F} || F <- [match, matches, part, split]] ++
        [{erlang, F} || F <- [binary_part, binary_to_list, crc32_combine, insert_element, is_record, make_tuple, setelement, function_exported, raise, error]] ++
        [{erlang, is_integer} || erlang:system_info(otp_release) >= "29"] ++
        [{lists, keyfind}, {lists, keymember}, {lists, keysearch}, {maps, put}, {maps, update}, {maps, get}, {unicode, characters_to_binary}, {unicode, characters_to_list}],
    each(Functions, fun(M, F, S) ->
        {A, S1} = pick(first(M, F), S), {B, S2} = pick(second(M, F), S1), {C, S3} = pick(third(M, F), S2), {[A, B, C], S3} end),
    ok.

%% A table stores tuples, but a compiled match specification can run on any terms.
specifications() ->
    Items = [item, 1, <<1>>, [a], #{}, {a, b}, 1.5, 1 bsl 80, [], [a | b], #{k => a}, fun erlang:abs/1, self(), {a, a}, {1, 1.0}],
    Identity = [{'$1', [], ['$1']}],
    Specs = [Identity, [{'_', [], ['$_']}], [{{a, '$1'}, [], ['$$']}], [{item, [], [literal]}],
        [{{'$1', '$1'}, [], ['$1']}], [{['$1'], [], ['$$']}], [{#{k => '$1'}, [], ['$1']}],
        [{'$1', [{is_number, '$1'}], ['$$']}], [{'_', [{'=:=', {element, 1, '$_'}, a}], ['$_']}],
        [{'_', [], [{element, 2, '$_'}]}], [{'_', [{'div', 1, 0}], [never]}, {'_', [], [next]}],
        [{'_', [], [{'div', 1, 0}]}]],
    [begin
        show({ets, match_spec_run}, [MS], fun() -> unordered(ets:match_spec_run(Items, ets:match_spec_compile(MS))) end),
        [begin
            Args = [unordered(X), MS],
            show({ets, test_ms}, Args, fun() -> unordered(ets:test_ms(X, MS)) end),
            [show({erlang, match_spec_test}, Args ++ [Kind], fun() -> unordered(erlang:match_spec_test(X, MS, Kind)) end)
                || Kind <- [table, trace]]
        end || X <- Items]
    end || MS <- Specs],
    [show({erlang, match_spec_test}, [unordered(X), trace], fun() ->
        unordered(erlang:match_spec_test([X], [{['$1'], [], [{message, '$1'}]}], trace))
    end) || X <- Items],
    show({erlang, match_spec_test}, [improper, trace], fun() ->
        erlang:match_spec_test([a, b | tail], [{'_', [], [{message, '$_'}]}], trace)
    end),
    Compiled = ets:match_spec_compile(Identity),
    [show({ets, match_spec_run}, [L], fun() -> ets:match_spec_run(L, Compiled) end) || L <- [[], [item | tail], [item, 1, <<1>>, [a], #{}, {a, b}]]],
    Long = lists:seq(1, 10001),
    show({ets, match_spec_run}, [long], fun() -> try ets:match_spec_run(Long, Compiled) =:= Long catch error:Why -> {error, Why} end end),
    ok.

%% The same as instructions, where the compiler has them.
operators() ->
    V = values(),
    lists:foldl(fun(O, S) -> many(?MANY, S, fun(S0) -> {A, S1} = pick(V, S0), {B, S2} = pick(V, S1), show(O, [A, B], fun() -> operator(O, A, B) end), S2 end) end, 7,
        ['+', '-', '*', '/', 'div', 'rem', 'band', 'bor', 'bxor', 'bsl', 'bsr', '<', '>', '=<', '>=', '==', '/=', '=:=', '=/=', '++', '--', guard, integer, bytes, float]),
    ok.

%% OTP's own modules that turn terms into text. Not through `io_lib:format/2`, which asks the code server before it
%% reports an error, and atoms not as terms: whether one needs quotes depends on `init` and `persistent_term`.
text() ->
    V = values() ++ [self(), make_ref(), fun text/0, fun() -> V0 = self(), V0 end, [self() | make_ref()], #{self() => make_ref()}],
    [show({io_lib_format, fwrite}, [F, plain(term, A)], fun() -> same(lists:flatten(io_lib_format:fwrite(F, [A]))) end) || A <- V, not atoms_in(A),
        F <- ["~p", "~w", "~tp", "~tw", "~0p", "~20p"]],
    [show({io_lib_format, fwrite}, [F, plain(term, A)], fun() -> same(lists:flatten(io_lib_format:fwrite(F, [A]))) end) || A <- V, F <- ["~s", "~ts", "~b", "~.16B", "~e", "~f", "~.3f", "~g", "~c", "~i", "~30.10.*s", "~q"]],
    [show({io_lib_format, fwrite}, [F, plain(term, A)], fun() -> same(lists:flatten(io_lib_format:fwrite(F, [A, 5]))) end) || A <- V, not atoms_in(A), F <- ["~P", "~W", "~tP"]],
    ok.

%% Random terms: the hash that programs store, their order, and maps that grow far beyond the 32 keys at which they change their form.
terms() ->
    S1 = many(4000, 11, fun(S) -> {T, S0} = term(S rem 5, S), show({erlang, phash2}, [S, unordered(T)], fun() -> {erlang:phash2(T), erlang:phash(T, 1 bsl 32)} end), S0 end),
    [show({erlang, F}, [T, N], fun() -> erlang:F(T, N) end) || T <- values(), N <- [1, 7, 1 bsl 27, 1 bsl 32, (1 bsl 32) + 1, 0, -1, a, 1.0], F <- [phash, phash2]],
    [show({erlang, phash2}, [node_of_another_time], fun() -> {erlang:phash2(binary_to_term(B)), erlang:phash(binary_to_term(B), 1000000)} end) || B <- strangers()],
    [show({erlang, phash2}, [a_fun], fun() -> {erlang:phash2(F), erlang:phash(F, 1 bsl 32)} end) || F <- [fun terms/0, fun(X) -> X end, fun(X) -> {X, S1} end, fun(X, Y) -> {X, Y, S1, strangers} end, fun erlang:phash2/1, fun ?MODULE:none/3]],
    [show({erlang, phash2}, [long, N], fun() -> erlang:phash2({binary:copy(<<"0123456789a">>, N), lists:duplicate(N, $x), lists:seq(1, N)}) end) || N <- [1, 23, 24, 100, 1000, 30000]],
    S2 = many(3000, S1, fun(S) ->
        {A, S3} = term(3, S), {B, S4} = term(3, S3),
        show(order, [S], fun() -> {A < B, A == B, A =:= B, A =:= binary_to_term(term_to_binary(A)), [erlang:phash2(X) || X <- lists:sort([A, B, a, [A]])]} end), S4 end),
    S3 = many(60, S2, fun(S) -> large_maps(S) end),
    New = [list_to_atom("made_" ++ [C | "_just_now"]) || C <- "qbxamcdzklvfnt"],
    S4 = many(150, S3, fun(S) -> small_maps(New, S) end),
    many(600, S4, fun pieces/1),
    ok.

%% Which binaries stay whole in a vector, and what is put together: that shows in what `writev` or a stream of `zstd` gets at once.
pieces(S) ->
    {Kind, S1} = random(4, S), {L, S2} = lists:mapfoldl(fun(_, SI) -> piece(SI) end, S1, lists:seq(1, Kind * 2 + 1)),
    Cut = fun(V) when is_list(V) -> [byte_size(B) || B <- V]; (B) -> {whole, byte_size(B)} end,
    %% Not `local`, which writes over the end of its memory in OTP if there is a fun.
    {O, S3} = pick([[], [], [], [{compressed, 0}], [compressed], [{compressed, 10}], [{minor_version, 1}]], S2),
    {Tail, S4} = pick([[], [], <<>>, binary:copy(<<"tail">>, 200), 1, a], S3),
    show({erlang, iolist_to_iovec}, [S], fun() -> V = erlang:iolist_to_iovec([[L | L] | Tail]), {Cut(V), erlang:md5(V)} end),
    show({erlang, iolist_to_iovec}, [first, S], fun() -> [Cut(erlang:iolist_to_iovec(X)) || X <- L, not is_integer(X)] end),
    show({erlang, term_to_iovec}, [S, O], fun() -> V = erlang:term_to_iovec({L, #{a => hd(L)}, fun() -> L end}, O), Cut(V) end),
    show({erlang, term_to_iovec}, [local, S], fun() -> Cut(erlang:term_to_iovec([Tail | L], [local])) end),
    show({erlang, term_to_iovec}, [back, S], fun() -> [[binary_to_term(iolist_to_binary(erlang:term_to_iovec(X))) =:= X, Cut(erlang:term_to_iovec(X))] || X <- [Tail | L]] end),
    S4.
piece(S) ->
    {Kind, S1} = random(9, S), {Near, S2} = random(5, S1), {Size, S3} = pick([64, 64, 512, 512, 3000, 20], S2), N = Size + Near - 2, {At, S4} = random(9, S3),
    <<_:At, Off:N/binary, _/bits>> = <<_:8, Sub/binary>> = binary:copy(<<"0123456789">>, 400),
    {case Kind of 0 -> At; 1 -> [N rem 256, [], At]; 2 -> Off; 3 -> binary:part(Sub, At, N); 4 -> [Off, [Off | Sub]]; 5 when At =:= 0 -> <<Off/binary, 1:3>>; _ -> binary:copy(<<"x">>, N) end, S4}.

%% The keys of a small map have an order that programs see: atoms in that in which they were made, those that are there from the start first.
small_maps(New, S) ->
    Some = New ++ [value, type, ok, error, true, false, name, id, undefined, size, 'DOWN', '', data, 'Host', call, 'GET', message, {made_z_just_now, 1}, {made_a_just_now, 1}, [value], [id], 3, 2.0, 2, <<"b">>, "", self()],
    Entry = fun(SI) -> {K, S1} = pick(Some, SI), {V, S2} = random(3, S1), {{K, V}, S2} end,
    {A, S3} = lists:mapfoldl(fun(_, SI) -> Entry(SI) end, S, lists:seq(1, 12)), {B, S4} = lists:mapfoldl(fun(_, SI) -> Entry(SI) end, S3, lists:seq(1, 6)),
    M = maps:from_list(A), N = maps:from_list(B), {K, _} = hd(B), Own = self(),
    Plain = fun(L) -> [case E of {Own, V} -> {me, V}; Own -> me; _ -> E end || E <- L] end,
    show({order, pairs}, [], fun() -> [Plain(maps:to_list(X)) || X <- [M, N, maps:merge(M, N), maps:put(K, 5, M), maps:remove(K, M), maps:without(maps:keys(N), M), maps:from_keys(maps:keys(N), 1), M#{value => 1, id => 2, type => 3}]] end),
    show({order, keys}, [], fun() -> {Plain(maps:keys(M)), maps:values(M), Plain(tuple_to_list(erts_internal:map_to_tuple_keys(M))), Plain([X || X := _ <- N])} end),
    Same = maps:map(fun(_, _) -> 1 end, M),
    show({order, compared}, [], fun() -> {M < N, N < M, M =:= maps:merge(N, M), M == maps:map(fun(_, V) -> float(V) end, M), [M < M#{X := 1} || X <- maps:keys(M)], [Same#{X := 0} < Same#{Y := 0} || X <- maps:keys(M), Y <- maps:keys(M)]} end),
    show({order, hashed}, [], fun() -> X = maps:remove(self(), M), {erlang:phash2(X), erlang:phash(X, 1 bsl 32), term_to_binary(X), term_to_binary(X, [deterministic]), Plain(maps:to_list(binary_to_term(term_to_binary(M))))} end),
    S4.

%% Two maps get and lose the same random keys. Each step is compared, and so is how both come out.
large_maps(S) ->
    {Kinds, S1} = pick([1, 2, 3, 4], S), {Most, S2} = pick([20, 40, 100, 700], S1),
    Key = fun(N) -> case N rem Kinds of 0 -> N; 1 -> {k, N}; 2 -> integer_to_binary(N); 3 -> [N, 1.5] end end,
    {A, S3} = grow(Most, Most, Key, #{}, S2),
    {B, S4} = grow(Most div 2, Most * 2, Key, #{}, S3),
    Say = fun(What, F) -> show({maps, What}, [Kinds, Most], F) end,
    Double = maps:from_list([{K, V} || K := V <- A] ++ [{K, V + 1} || K := V <- A]),
    Say(sizes, fun() -> {map_size(A), map_size(B)} end),
    [Say(M, fun() -> maps:M(A, B) end) || M <- [merge, intersect]],
    Say(update_all, fun() -> A#{1 => one, {k, 1} => two, <<"5">> => three} end),
    Say(update_exact, fun() -> A#{1 := one, {k, 1} := two} end),
    Say(without, fun() -> maps:without(maps:keys(B), A) end),
    Say(with, fun() -> maps:with(maps:keys(B), A) end),
    Say(filter, fun() -> maps:filter(fun(_, V) -> V rem 3 =:= 0 end, A) end),
    Say(map, fun() -> maps:map(fun(K, V) -> {K, V} end, B) end),
    Say(fold, fun() -> maps:fold(fun(_, V, N) -> N + V end, 0, A) end),
    Say(ordered, fun() -> maps:to_list(maps:iterator(A, ordered)) end),
    Say(reversed, fun() -> maps:to_list(maps:iterator(B, reversed)) end),
    Say(stepped, fun() -> lists:sort(step(maps:next(maps:iterator(A)))) end),
    Say(stepped_ordered, fun() -> step(maps:next(maps:iterator(A, ordered))) end),
    Say(compared, fun() -> {A < B, A == B, Double =:= maps:map(fun(_, V) -> V + 1 end, A), A == maps:map(fun(_, V) -> float(V) end, A), A =:= maps:from_list(lists:reverse(maps:to_list(A)))} end),
    Say(as_key, fun() -> M = #{A => 1, B => 2}, {map_get(maps:from_list(maps:to_list(B)), M), erlang:phash2(M), is_map_key(#{}, M)} end),
    Say(encoded, fun() -> binary_to_term(term_to_binary(A)) =:= A end),
    Say(packed, fun() -> [term_to_binary({A, [B]}, [deterministic | O]) || O <- [[], [compressed], [{compressed, 1}, {minor_version, 1}], [{compressed, 9}]]] end),
    Say(shrunk, fun() -> lists:foldl(fun maps:remove/2, A, lists:nthtail(5, lists:sort(maps:keys(A)))) end),
    Say(taken, fun() -> [element(1, maps:take(K, A)) || K <- maps:keys(B), is_map_key(K, A)] =:= [map_get(K, A) || K <- maps:keys(B), is_map_key(K, A)] end),
    S4.
grow(0, _, _, M, S) -> {M, S};
grow(N, Range, Key, M, S) ->
    {R, S1} = random(Range, S), {Remove, S2} = random(5, S1),
    grow(N - 1, Range, Key, case Remove of 0 -> maps:remove(Key(R), M); _ -> M#{Key(R) => N} end, S2).
step({K, V, I}) -> [{K, V} | step(maps:next(I))];
step(none) -> [].

random(N, S) -> Next = (S * 1103515245 + 12345) band 16#7fffffff, {(Next bsr 8) rem N, Next}.

%% A term of this depth.
term(0, S) -> pick(values(), S);
term(Depth, S) ->
    {Kind, S1} = random(8, S), {N, S2} = random(6, S1),
    {Parts, S3} = parts(N, Depth - 1, S2),
    {case Kind of
        0 -> list_to_tuple(Parts);
        1 -> Parts;
        2 -> maps:from_list([{P, N} || P <- Parts]);
        3 -> maps:from_list([{{P, I}, I} || P <- Parts, I <- lists:seq(1, 9)]);
        4 -> [1, 2, 3 | list_to_tuple(Parts)];
        5 -> {Parts, <<S:N, S:37>>, S bsl N};
        6 -> [$a, $b, 300, $c | Parts];
        7 -> #{Parts => list_to_tuple(Parts)}
    end, S3}.
parts(0, _, S) -> {[], S};
parts(N, Depth, S) -> {T, S1} = term(Depth, S), {Rest, S2} = parts(N - 1, Depth, S1), {[T | Rest], S2}.

%% Processes, ports and references of a node that nobody can reach, and funs of a module that nobody has.
strangers() ->
    Node = <<119, 7, "a@b.com">>,
    [<<131, 88, Node/binary, N:32, 5:32, 3:32>> || N <- [0, 1, 77, 32767, 32768, 1 bsl 27]] ++
        [<<131, 89, Node/binary, N:32, 3:32>> || N <- [0, 1, 77, 1 bsl 27]] ++ [<<131, 120, Node/binary, N:64, 3:32>> || N <- [0, 1, 1 bsl 27, 1 bsl 35]] ++
        [<<131, 90, 3:16, Node/binary, 3:32, A:32, 5:32, 9:32>> || A <- [0, 1, 77, 200000]] ++ [<<131, 113, 119, 1, "m", 119, 1, "f", 97, 2>>].

atoms_in(A) when is_atom(A) -> true;
atoms_in([H | T]) -> atoms_in(H) orelse (T =/= [] andalso atoms_in(T));
atoms_in(T) when is_tuple(T) -> atoms_in(tuple_to_list(T));
atoms_in(M) when is_map(M) -> atoms_in(maps:to_list(M));
atoms_in(F) -> is_function(F).

%% Numbers of processes, references and funs are not the same everywhere.
same([$# | T]) -> [$# | numberless(T)];
same([$< | T]) -> [$< | numberless(T)];
same(T) -> case string:find(T, "#Ref<") of nomatch -> T; _ -> numberless(T) end.
numberless(T) -> [C || C <- T, C < $0 orelse C > $9].

operator('+', A, B) -> A + B;
operator('-', A, B) -> A - B;
operator('*', A, B) -> A * B;
operator('/', A, B) -> A / B;
operator('div', A, B) -> A div B;
operator('rem', A, B) -> A rem B;
operator('band', A, B) -> A band B;
operator('bor', A, B) -> A bor B;
operator('bxor', A, B) -> A bxor B;
operator('bsl', _, B) when is_integer(B), B > 1000 -> skipped;
operator('bsl', A, B) -> A bsl B;
operator('bsr', A, B) -> A bsr B;
operator('<', A, B) -> A < B;
operator('>', A, B) -> A > B;
operator('=<', A, B) -> A =< B;
operator('>=', A, B) -> A >= B;
operator('==', A, B) -> A == B;
operator('/=', A, B) -> A /= B;
operator('=:=', A, B) -> A =:= B;
operator('=/=', A, B) -> A =/= B;
operator('++', A, B) -> A ++ B;
operator('--', A, B) -> A -- B;
operator(guard, A, B) when A + B > 3; element(B, A) =:= a; hd(A) =:= B; map_get(A, B) > 0; byte_size(A) > B; length(A) =:= length(B); A =:= tl(B) -> yes;
operator(guard, _, _) -> no;
operator(integer, A, B) when is_integer(B), B >= 0, B =< 256 ->
    X = <<1:1, A:B, A:B/little, A:B/signed>>,
    <<_:1, P:B, Q:B/little, R:B/signed-little>> = X,
    {X, P, Q, R};
operator(integer, _, _) -> no;
operator(bytes, A, B) ->
    X = <<A/bitstring, B/bitstring>>,
    {X, case X of <<H:3, _/bitstring>> -> H; _ -> none end, case X of <<_, T/binary>> -> T; _ -> none end, case X of <<C/utf8, _/bitstring>> -> C; _ -> none end};
operator(float, A, B) ->
    X = <<A/float, B:32/float-little, A:16/float>>,
    <<P/float, Q:32/float-little, _:16>> = X,
    {X, P, Q}.

%% ---- which values

first(binary, F) when F =/= encode_unsigned -> fun() -> binaries() end;
first(maps, from_keys) -> fun() -> lists() end;
first(math, _) -> fun() -> [1 bsl 1100 | numbers()] end;
first(erlang, F) when F =:= float_to_binary; F =:= float_to_list -> fun() -> floats() end;
first(erlang, F) when F =:= integer_to_list; F =:= integer_to_binary; F =:= is_integer; F =:= convert_time_unit -> fun() -> numbers() end;
first(erlang, F) when F =:= binary_part; F =:= binary_to_list; F =:= binary_to_term; F =:= binary_to_integer; F =:= split_binary; F =:= binary_to_atom -> fun() -> binaries() end;
first(erlang, F) when F =:= delete_element; F =:= element; F =:= insert_element; F =:= make_tuple; F =:= setelement -> fun() -> [0, 1, 2, 3, 4] end;
first(_, F) when F =:= list_to_integer; F =:= member; F =:= reverse; F =:= characters_to_list; F =:= characters_to_binary -> fun() -> lists() ++ binaries() end;
first(erlang, raise) -> fun() -> [error, exit, throw, a] end;
first(erlang, function_exported) -> fun() -> [erlang, calls, lists, nothing] end;
first(maps, _) -> fun() -> [a, b, "k", 1, 1.0, []] ++ maps() end;
first(_, _) -> fun() -> values() end.

second(binary, F) when F =:= match; F =:= matches; F =:= split -> fun() -> [[<<"a">>, <<"bc">>], [<<"b">>, <<"bca">>, <<"ab">>], <<"c">>, <<"ca">>, <<"abc">>, []] ++ binaries() end;
second(binary, copy) -> fun() -> [0, 1, 2, 5, -1, 1 bsl 70, a, 1.0] end;
second(_, F) when F =:= float_to_binary; F =:= float_to_list; F =:= term_to_binary; F =:= binary_to_term -> fun() -> options() end;
second(_, F) when F =:= integer_to_list; F =:= integer_to_binary; F =:= list_to_integer; F =:= binary_to_integer -> fun() -> [2, 8, 10, 16, 36, 1, 37, 0, a, 1 bsl 64] end;
second(_, F) when F =:= part; F =:= binary_part; F =:= at; F =:= binary_to_list; F =:= split_binary -> fun() -> [0, 1, 2, 3, 4, -1, {0, 1}, {2, -1}, {1, 2}, {0, 9}, 1 bsl 64] end;
second(_, F) when F =:= delete_element; F =:= element; F =:= insert_element; F =:= setelement -> fun() -> tuples() ++ [a, []] end;
second(erlang, raise) -> fun() -> values() end;
second(erlang, function_exported) -> fun() -> [abs, one, map, start, nothing, 1] end;
second(erlang, F) when F =:= 'bsl' -> fun() -> [0, 1, 3, 64, 100, -1, -64, -(1 bsl 64), a, 1.0, 1 bsl 64, 10000000] end;
second(lists, F) when F =:= keyfind; F =:= keymember; F =:= keysearch -> fun() -> [0, 1, 2, 3, a, 1 bsl 64] end;
second(unicode, _) -> fun() -> [latin1, utf8, unicode, utf16, {utf16, little}, utf32, {utf32, big}, {utf32, little}, bad] end;
second(erlang, is_function) -> fun() -> [0, 1, 2, -1, a, 1 bsl 64] end;
second(erlang, is_integer) -> fun() -> numbers() end;
second(erlang, make_tuple) -> fun() -> values() end;
second(math, _) -> fun() -> [1 bsl 1100 | numbers()] end;
second(maps, merge) -> fun() -> maps() ++ [a] end;
second(maps, F) when F =:= find; F =:= get; F =:= is_key; F =:= remove; F =:= take -> fun() -> maps() ++ [a] end;
second(_, _) -> fun() -> values() end.

third(binary, part) -> second(binary, part);
third(erlang, F) when F =:= binary_part; F =:= binary_to_list -> second(erlang, F);
third(binary, _) -> fun() -> options() end;
third(erlang, F) when F =:= is_record; F =:= function_exported -> fun() -> [0, 1, 2, 3, -1, a, 1 bsl 64] end;
third(erlang, is_integer) -> fun() -> numbers() end;
third(erlang, make_tuple) -> fun() -> [[], [{1, a}], [{2, b}, {1, c}], [{9, a}], [{0, a}], [a], a, [{1, a} | x]] end;
third(erlang, raise) -> fun() -> [[], [{a, b, 1, []}], [{a, b, [1], [{file, "x"}, {line, 3}]}], [{a, b, 1}], a, [a], [{a, b}], [{a, b, 1} | x], [{a, 1, 1, []}], [{a, b, 1, x}],
    [{a, b, 1}, {fun erlang:abs/1, [1]}], [{fun erlang:abs/1, 1}], [{fun erlang:abs/1, [1], [x]}], [{fun erlang:abs/1, [], a}], [{fun erlang:abs/1, 1, 2, 3}], [{}], [{a, b, x}]] end;
third(erlang, error) -> fun() -> [[], [{error_info, #{}}], a, [a]] end;
third(lists, _) -> fun() -> lists() end;
third(maps, _) -> fun() -> maps() end;
third(unicode, _) -> second(unicode, a);
third(_, _) -> fun() -> values() end.

%% ---- how

each(Functions, Arguments) ->
    lists:foldl(fun({M, F}, S) -> many(?MANY, S, fun(S0) -> {A, S1} = Arguments(M, F, S0), call(M, F, A), S1 end) end, 1, Functions).

many(0, S, _) -> S;
many(N, S, F) -> many(N - 1, F(S), F).

pick(F, S) when is_function(F) -> pick(F(), S);
pick(List, S) ->
    Next = (S * 1103515245 + 12345) band 16#7fffffff,
    {lists:nth((Next bsr 8) rem length(List) + 1, List), Next}.

%% Not a function of its arguments, or more memory than one would like.
call(erlang, 'bsl', [_, B]) when is_integer(B), B > 1000, B < 5000000 -> ok;
call(M, F, A) -> show({M, F}, A, fun() -> apply(M, F, A) end).

show(What, Arguments, Run) ->
    fresh(),
    Said = try plain(What, Run())
        catch C:R:Trace -> {C, R, case Trace of [{M, F, A, Place} | _] -> {M, F, unordered(A), lists:keydelete(line, 1, lists:keydelete(file, 1, Place))}; _ -> Trace end}
    end,
    erlang:display({What, Arguments, Said}).

%% With a whole time slice ahead, where there are any. A function that runs out of its slice on the BEAM goes on under
%% another name, and then that name is in the stack trace: `md5_trap` for `md5`, once in a while.
fresh() ->
    case erlang:is_builtin(erlang, yield, 0) of true -> erlang:yield(); false -> true end.

%% The order of the keys of a map is not defined.
unordered(M) when is_map(M) -> {map, lists:sort(fun(A, B) -> erts_internal:cmp_term(A, B) =< 0 end, [{unordered(K), unordered(V)} || {K, V} <- maps:to_list(M)])};
unordered([H | T]) -> [unordered(H) | unordered(T)];
unordered(T) when is_tuple(T) -> list_to_tuple([unordered(E) || E <- tuple_to_list(T)]);
unordered(X) when is_pid(X); is_reference(X) -> opaque;
unordered(T) -> T.
plain({maps, F}, List) when F =:= keys; F =:= values -> lists:sort(List);
plain({erlang, term_to_binary}, <<131, 116, _/binary>> = B) -> {byte_size(B), plain(map, binary_to_term(B))};
plain(_, X) when is_pid(X); is_reference(X); is_function(X) -> opaque;
plain(term, X) when is_list(X); is_map(X) -> unordered(X);
plain(_, X) when is_map(X) -> {map, lists:sort(maps:to_list(X))};
plain({erlang, system_time}, _) -> time;
plain(_, X) when is_float(X) -> {X, <<X/float>>};
plain(_, X) -> X.
