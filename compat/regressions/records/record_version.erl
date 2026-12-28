-module(record_version).
-export([new/0, read/1, update/1, literal/0]).
-export_record([item]).
-ifdef(NEW).
-record #item{added = 99, value = new}.
-else.
-record #item{value = old}.
-endif.
new() -> #item{}.
read(R) -> R#item.value.
update(R) -> R#item{value=updated}.
literal() -> {replace,me}.
