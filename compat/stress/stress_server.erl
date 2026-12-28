-module(stress_server).
-behaviour(gen_server).
-export([init/1, handle_call/3, handle_cast/2]).
init(_) -> {ok, 0}.
handle_call({add, N}, _, S) -> {reply, N * 2, S + N};
handle_call(total, _, S) -> {reply, S, S}.
handle_cast(_, S) -> {noreply, S}.
