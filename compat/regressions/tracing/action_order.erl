-module(action_order).
-export([run/0]).
run() ->
    L = {message,left}, R = {message,right}, F = {'div',1,0},
    Cases = [{Op,L,R} || Op <- ['and','or','andalso','orelse','andthen','xor']] ++
        [{Op,A,R} || Op <- ['and','or','andalso','orelse'], A <- [bad,F,true,false]] ++
        [{'and',L,F,R},{'or',L,bad,R}],
    [erlang:display({actions,D,[one(D,T) || T <- Cases]}) || D <- [0,29,30,31,32,33,64]],ok.
one(0,T) ->
    case erlang:match_spec_test([], [{'_',[],[T]}], trace) of {ok,R,_,_} -> R; _ -> rejected end;
one(N,T) -> one(N-1,{'andalso',true,T}).
