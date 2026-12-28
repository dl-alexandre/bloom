-module(record_versions).
-export([run/0]).

%% A LitT containing RECORD_EXT is legal even though the compiler usually
%% emits put_record for constant expressions. Replace a single tuple literal.
literal(Beam, Value) ->
    {ok,record_version,Chunks} = beam_lib:all_chunks(Beam),
    {"LitT",<<0:32,1:32,_:32,B/binary>>} = lists:keyfind("LitT",1,Chunks),
    {replace,me} = binary_to_term(B),
    Bytes = term_to_binary(Value),
    Data = <<0:32,1:32,(byte_size(Bytes)):32,Bytes/binary>>,
    {ok,Result} = beam_lib:build_module(lists:keyreplace("LitT",1,Chunks,{"LitT",Data})),
    Result.

run() ->
    {ok,B1}=file:read_file("old.beam"),
    {ok,B2}=file:read_file("new.beam"),
    {module,record_version}=code:load_binary(record_version,"old.beam",B1),
    Old=record_version:new(),
    T=ets:new(versions,[set]),
    true=ets:insert(T,{old,Old}),
    {module,record_version}=code:load_binary(record_version,"new.beam",literal(B2,Old)),
    _=code:purge(record_version),
    erlang:garbage_collect(),
    [{old,Old}]=ets:lookup(T,old),
    true=ets:delete(T),
    Old=record_version:literal(),
    old=record_version:read(Old),
    new=record_version:read(record_version:new()),
    Changed=record_version:update(Old),
    [value]=records:get_field_names(Changed),
    updated=record_version:read(Changed),
    true=code:delete(record_version),
    _=code:purge(record_version),
    erlang:garbage_collect(),
    Old=binary_to_term(term_to_binary(Old)),
    {Old,Changed}.
