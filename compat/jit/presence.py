"""Probe the same compiled site before and after replacing, deleting and purging code."""
import os
import reload
reload.DRIVER = reload.DRIVER.replace("say(done, renewed:version()), 0.", """say(last_version, renewed:version()),
    M = id(renewed),
    say(present, present(M, 50)), say(delete, code:delete(M)),
    say(deleted, present(M, 50)), say(purged, code:purge(M)),
    say(gone, present(M, 50)),
    {module, renewed} = code:load_binary(M, "renewed", reload_texts:get(1)),
    say(back, present(M, 50)), say(done, renewed:version()), 0.
id(X) -> X.
present(_, 0) -> 0;
present(M, N) ->
    case erlang:module_loaded(M) of
        true -> 1 + present(M, N-1);
        false -> present(M, N-1)
    end.""").replace("say(loaded,", "say(presence, present(id(renewed), 50)), say(loaded,")
os.environ["ERL_COMPILER_OPTIONS"] = "deterministic"
reload.main()
