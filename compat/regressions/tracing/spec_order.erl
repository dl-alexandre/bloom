-module(spec_order).
-export([run/0]).
run() ->
    Fail = {'div',1,0},
    Ops = [{'andalso',false,Fail},{'orelse',true,Fail},{'andalso',true,x},
           {'orelse',false,x},{'andalso',x,true},{'or',true,x},{'and',false,x},
           {'or',true,Fail},{'and',false,Fail},{'is_atom',Fail},{'=:=',Fail,'EXIT'},
           {'and',x},{'or',x},{'andthen',true,foo},{'-',10,3},{'binary_part',<<1,2,3>>,1,1}],
    Actions = [{Op,{message,left},{message,right}} || Op <- ['and','or','andalso','orelse','=:=']],
    [erlang:display({D,[test(D,T) || T <- Ops],[order(D,T) || T <- Actions]}) || D <- [0,29,30,31,32,33,64,1000]], ok.
wrap(0,T) -> T;
wrap(D,T) -> wrap(D-1,{'andalso',true,T}).
test(D,T) ->
    E = wrap(D,T),
    {ms([{a,[E],[matched]}],table,a),ms([{a,[],[E]}],table,a)}.
order(D,T) -> ms([{'_',[],[wrap(D,T)]}],trace,[]).
ms(S,K,V) -> case erlang:match_spec_test(V,S,K) of {ok,R,_,_} -> R; _ -> rejected end.
