%% TLS for the loopback carrier. OTP inet_tls_dist uses packet 4 from
%% the first handshake message, not just after nodeup.
-module(bleam_tls_dist).
-export([listen/2, accept/1, accept_connection/5, setup/5, select/1, close/1]).

select(Node) ->
    case dist_util:split_node(Node) of
        {node,_,"127.0.0.1"} -> true;
        _ -> false
    end.
listen(Name,Host) -> bleam_dist:listen(Name,Host,tls).
accept(L) -> bleam_dist:accept(L).
accept_connection(A,S,Me,Allowed,Timeout) ->
    bleam_dist:accept_connection(A,S,Me,Allowed,Timeout).
setup(Node,Type,Me,_,Timeout) -> bleam_dist:setup(Node,Type,Me,tls,Timeout).
close(L) -> bleam_dist:close(L).
