%% Modules that no compiler writes: each does one thing that compiled code must not be asked to do. OTP's own assembler makes the files, and nothing
%% has looked at the code before. `hostile.py` says what becomes of them.
-module(hostile).
-export([write/1, names/0]).

names() -> [element(1, T) || T <- all()].

%% Writes every file, and `list` with a line for each: the name, and what it is about.
write(Dir) ->
    L = [begin ok = file:write_file(filename:join(Dir, atom_to_list(N) ++ ".beam"), change(How, module(N, {Body, More}))), [atom_to_list(N), "\t", About, "\n"] end || {N, About, Body, How, More} <- [whole(T) || T <- all()]],
    ok = file:write_file(filename:join(Dir, "list"), L).

%% `start/0` calls `run/2` with a list and a tuple. A body is what comes behind the `func_info` of `run/2`, and may bring functions of its own.
module(N, {Body, More}) ->
    Fs = [{function, start, 0, 2, [{label, 1}, {func_info, {atom, N}, {atom, start}, 0}, {label, 2}, {allocate, 0, 0},
              {move, {literal, [1, 2, 3]}, {x, 0}}, {move, {literal, {a, 2, "c"}}, {x, 1}}, {call, 2, {f, 4}}, {move, {integer, 0}, {x, 0}}, {deallocate, 0}, return]},
          {function, run, 2, 4, [{label, 3}, {func_info, {atom, N}, {atom, run}, 2}, {label, 4} | Body]} | More],
    Exports = [{start, 0}, {run, 2}],
    %% OTP 29 has one more part.
    Code = case list_to_integer(erlang:system_info(otp_release)) >= 29 of true -> {N, Exports, [], #{}, Fs, 40}; false -> {N, Exports, [], Fs, 40} end,
    {ok, B} = beam_asm:module(Code, [], [], []),
    B.
whole({N, About, Body, How}) -> {N, About, Body, How, []};
whole(T) -> T.

change(none, B) -> B;
%% Another byte in a chunk: where `Old` is found, `New` stands instead.
change({Chunk, Old, New}, B) ->
    {ok, _, Cs} = beam_lib:all_chunks(B),
    {Chunk, C} = lists:keyfind(Chunk, 1, Cs),
    [_ | _] = binary:matches(C, Old),
    {ok, R} = beam_lib:build_module(lists:keyreplace(Chunk, 1, Cs, {Chunk, binary:replace(C, Old, New)})),
    R.

ext(M, F, A) -> {extfunc, M, F, A}.

all() ->
    [%% nothing wrong: what the others are compared with
     {good, "nothing is wrong", [{test, is_nonempty_list, {f, 3}, [{x, 0}]}, {get_list, {x, 0}, {x, 0}, {x, 2}}, return], none},
     %% labels and jumps
     {jump_nowhere, "a jump to a label that is not there", [{jump, {f, 39}}], none},
     {jump_zero, "a jump to label 0", [{jump, {f, 0}}], none},
     {jump_inside, "a jump into another function that has a frame", [{jump, {f, 6}}], none, more([{allocate, 3, 0}, {label, 6}, {move, {y, 2}, {x, 0}}, {deallocate, 3}, return])},
     {call_nowhere, "a call of a label that is not there", [{allocate, 0, 0}, {call, 2, {f, 39}}, {deallocate, 0}, return], none},
     {call_inside, "a call into the middle of a function", [{allocate, 0, 0}, {call, 0, {f, 6}}, {deallocate, 0}, return], none, more([{allocate, 3, 0}, {label, 6}, {move, {y, 2}, {x, 0}}, {deallocate, 3}, return])},
     {call_fewer, "a call with fewer arguments than the function has", [{allocate, 0, 0}, {call, 0, {f, 4}}, {deallocate, 0}, return], none},
     {select_nowhere, "a choice that leads nowhere", [{select_val, {x, 0}, {f, 3}, {list, [{atom, a}, {f, 39}]}}], none},
     {catch_nowhere, "a handler that is not there", [{allocate, 1, 0}, {'catch', {y, 0}, {f, 39}}, {call_ext, 0, ext(erlang, node, 0)}, {deallocate, 1}, return], none},
     {catch_elsewhere, "a handler that is no handler", [{allocate, 1, 0}, {'catch', {y, 0}, {f, 5}}, {move, {atom, no}, {x, 0}}, {call_ext, 1, ext(erlang, error, 1)}, {deallocate, 1}, return, {label, 5}, {move, {x, 9}, {x, 0}}, {get_list, {x, 0}, {x, 0}, {x, 1}}, {deallocate, 1}, return], none},
     {falls_through, "a function that ends without an end", [{move, {integer, 1}, {x, 0}}], none, more([{move, {integer, 2}, {x, 0}}, return])},
     {falls_out, "the last function ends without an end", [{move, {integer, 1}, {x, 0}}], none},
     %% registers
     {x_high, "an X register above the last one", [{move, {x, 1024}, {x, 0}}, return], none},
     {x_far, "a fun that takes more arguments than there are registers", [{allocate, 0, 0}, {call_fun, 5000}, {deallocate, 0}, return], none},
     {y_no_frame, "a Y register without a frame", [{move, {y, 0}, {x, 0}}, return], none},
     {y_beyond, "a Y register behind the frame", [{allocate, 1, 0}, {move, {y, 4}, {x, 0}}, {deallocate, 1}, return], none},
     {y_write, "the return address is overwritten", [{allocate, 1, 0}, {move, {integer, 77}, {y, 1}}, {deallocate, 1}, return], none},
     {y_high, "a Y register above the last one", [{allocate, 1, 0}, {move, {integer, 77}, {y, 5000}}, {deallocate, 1}, return], none},
     {x_unset, "a register that nobody has written", [{get_list, {x, 700}, {x, 0}, {x, 1}}, return], none},
     {x_after_call, "a register that a call has not kept", [{allocate, 0, 2}, {move, {x, 0}, {x, 5}}, {call_ext, 0, ext(erlang, garbage_collect, 0)}, {move, {x, 5}, {x, 0}}, {deallocate, 0}, return], none},
     {fr_high, "a floating point register above the last one", [{fmove, {float, 1.0}, {fr, 2000}}, return], none},
     {write_constant, "a value is written to a constant", [{move, {x, 0}, {integer, 3}}, return], none},
     {write_atom, "an element is written to an atom", [{get_tuple_element, {x, 1}, 0, {atom, a}}, return], none},
     %% the stack
     {frame_smaller, "less is dropped than there is", [{allocate, 3, 2}, {move, {x, 0}, {y, 0}}, {deallocate, 1}, return], none},
     {frame_larger, "more is dropped than there is", [{allocate, 1, 2}, {deallocate, 9}, return], none},
     {frame_none, "a frame is dropped that is not there", [{deallocate, 2}, return], none},
     {frame_twice, "a frame in a frame", [{allocate, 1, 2}, {allocate, 1, 2}, {deallocate, 1}, return], none},
     {frame_kept, "a return with a frame", [{allocate, 1, 2}, return], none},
     {frame_ways, "two ways with different frames meet", [{test, is_atom, {f, 5}, [{x, 0}]}, {allocate, 1, 2}, {jump, {f, 6}}, {label, 5}, {allocate, 4, 2}, {label, 6}, {deallocate, 4}, return], none},
     {frame_huge, "a frame wider than there are registers", [{allocate, 100000, 2}, {move, {x, 0}, {y, 0}}, {deallocate, 100000}, return], none},
     {trim_more, "more is cut off than there is", [{allocate, 1, 2}, {trim, 7, 0}, {deallocate, 0}, return], none},
     {catch_copied, "the mark of a handler is copied to another function", [{allocate, 1, 0}, {'catch', {y, 0}, {f, 5}}, {move, {y, 0}, {x, 0}}, {call, 1, {f, 6}}, {label, 5}, {catch_end, {y, 0}}, {deallocate, 1}, return], none, more(6, [{allocate, 4, 1}, {move, {x, 0}, {y, 2}}, {move, {atom, no}, {x, 0}}, {call_ext, 1, ext(erlang, error, 1)}, {deallocate, 4}, return])},
     %% what the terms are
     {element_integer, "an element of a number", [{move, {integer, 16#7ffffffff0}, {x, 1}}, {get_tuple_element, {x, 1}, 5, {x, 0}}, return], none},
     {element_beyond, "an element behind the last one", [{get_tuple_element, {x, 1}, 3000, {x, 0}}, return], none},
     {element_list, "an element of a list", [{get_tuple_element, {x, 0}, 2, {x, 0}}, return], none},
     {list_atom, "the head of an atom", [{move, {atom, a}, {x, 0}}, {get_list, {x, 0}, {x, 0}, {x, 1}}, return], none},
     {head_tuple, "the head of a tuple", [{get_hd, {x, 1}, {x, 0}}, return], none},
     {tail_integer, "the tail of a number", [{move, {integer, 16#7ffffffff0}, {x, 1}}, {get_tl, {x, 1}, {x, 0}}, return], none},
     {arity_integer, "the size of a number", [{move, {integer, 16#7ffffffff0}, {x, 1}}, {test, test_arity, {f, 3}, [{x, 1}, 2]}, return], none},
     {choose_arity, "a choice by the size of a list", [{select_tuple_arity, {x, 0}, {f, 3}, {list, [2, {f, 3}]}}], none},
     {update_smaller, "a record is taken for a larger one", [{test_heap, 200, 2}, {update_record, {atom, copy}, 100, {x, 1}, {x, 0}, {list, [1, {atom, z}]}}, return], none},
     {update_outside, "a field behind the last one is changed", [{test_heap, 200, 2}, {update_record, {atom, copy}, 3, {x, 1}, {x, 0}, {list, [90, {atom, z}]}}, return], none},
     {float_atom, "an atom is taken for a float", [{move, {atom, a}, {x, 1}}, {fmove, {x, 1}, {fr, 0}}, {fmove, {fr, 0}, {x, 0}}, return], none},
     {map_list, "a list is taken for a map", [{get_map_elements, {f, 3}, {x, 0}, {list, [{atom, a}, {x, 0}]}}, return], none},
     {map_integer, "a number is taken for a map", [{move, {integer, 16#7ffffffff0}, {x, 1}}, {test, has_map_fields, {f, 3}, {x, 1}, {list, [{atom, a}]}}, return], none},
     {match_tuple, "a tuple is taken for a match", [{bs_match, {f, 3}, {x, 1}, {commands, [{ensure_at_least, 8, 1}, {integer, 1, {literal, []}, 8, 1, {x, 0}}]}}, return], none},
     {match_position, "a match goes on far behind its end", [{move, {literal, <<1, 2, 3>>}, {x, 0}}, {test, bs_start_match3, {f, 3}, 1, [{x, 0}], {x, 1}}, {move, {integer, 16#fffffff0}, {x, 2}}, {bs_set_position, {x, 1}, {x, 2}}, {bs_match, {f, 3}, {x, 1}, {commands, [{ensure_at_least, 8, 1}, {integer, 1, {literal, []}, 8, 1, {x, 0}}]}}, return], none},
     {match_before, "a match goes back before its start", [{move, {literal, <<1, 2, 3>>}, {x, 0}}, {test, bs_start_match3, {f, 3}, 1, [{x, 0}], {x, 1}}, {move, {integer, -800000}, {x, 2}}, {bs_set_position, {x, 1}, {x, 2}}, {bs_match, {f, 3}, {x, 1}, {commands, [{ensure_at_least, 8, 1}, {integer, 1, {literal, []}, 8, 1, {x, 0}}]}}, return], none},
     {element_binary, "a field of a binary is taken for a term", [{move, {literal, <<1, 2, 3>>}, {x, 1}}, {get_tuple_element, {x, 1}, 0, {x, 1}}, {get_tuple_element, {x, 1}, 0, {x, 1}}, {get_tuple_element, {x, 1}, 1, {x, 0}}, return], none},
     %% what they give to others
     {gives_unset, "a register that nobody has written goes to a module of OTP", [{allocate, 0, 2}, {move, {x, 700}, {x, 0}}, {call_ext, 1, ext(lists, reverse, 1)}, {deallocate, 0}, return], none},
     {gives_forged, "a number made from the inside of a binary goes to a module of OTP as a list", [{allocate, 0, 2}, {move, {literal, <<1:400>>}, {x, 1}}, {get_tuple_element, {x, 1}, 0, {x, 1}}, {get_tuple_element, {x, 1}, 2, {x, 0}}, {test_heap, 2, 1}, {put_list, {x, 0}, {x, 0}, {x, 0}}, {call_ext, 1, ext(lists, reverse, 1)}, {call_ext, 1, ext(lists, sort, 1)}, {deallocate, 0}, return], none},
     %% tables
     {no_atom, "an atom that is not in the table", [{move, {atom, a}, {x, 0}}, return], {"Code", <<64, 66, 3>>, <<64, 242, 3>>}},
     {no_literal, "a literal that is not in the table", [{move, {literal, {no, literal}}, {x, 0}}, return], {"Code", <<64, 71, 32, 3>>, <<64, 71, 240, 3>>}},
     {no_import, "a function that is not in the table of imports", [{allocate, 0, 0}, {call_ext, 0, ext(erlang, node, 0)}, {deallocate, 0}, return], {"Code", <<7, 0, 0, 18>>, <<7, 0, 240, 18>>}},
     {no_fun, "a fun that is not in the table", [{test_heap, {alloc, [{words, 0}, {floats, 0}, {funs, 1}]}, 2}, {make_fun3, {f, 6}, 0, 0, {x, 0}, {list, []}}, {allocate, 0, 1}, {call_fun, 0}, {deallocate, 0}, return], {"Code", <<171, 0, 3>>, <<171, 240, 3>>}, more(6, 0, [{move, {integer, 3}, {x, 0}}, return])},
     {fun_captures, "a fun with fewer values than its function takes", [{test_heap, {alloc, [{words, 0}, {floats, 0}, {funs, 1}]}, 2}, {make_fun3, {f, 6}, 0, 0, {x, 0}, {list, []}}, {allocate, 0, 1}, {call_fun, 0}, {deallocate, 0}, return], {"FunT", <<0:32, 6:32, 0:32, 0:32>>, <<3:32, 6:32, 0:32, 3:32>>}, more(6, 0, [{move, {integer, 3}, {x, 0}}, return])},
     {string_beyond, "a string behind the last one", [{move, {literal, <<1, 2, 3>>}, {x, 0}}, {test, bs_start_match3, {f, 3}, 1, [{x, 0}], {x, 1}}, {test, bs_match_string, {f, 3}, [{x, 1}, 8, {string, <<1>>}]}, return], {"Code", <<132, 53, 19, 128, 0>>, <<132, 53, 19, 128, 16#18, 16#7f, 16#ff>>}}].
more(Body) -> more(7, Body).
more(Entry, Body) -> more(Entry, 1, Body).
more(Entry, Arity, Body) -> [{function, more, Arity, Entry, [{label, 10}, {func_info, {atom, x}, {atom, more}, Arity}, {label, Entry} | Body]}].
