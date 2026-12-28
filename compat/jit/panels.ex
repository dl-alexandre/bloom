defmodule Panel do
  @keys for i <- 1..384, do: :binary.copy(<<i::64>>, 16)
  defp build(0, _, s), do: s
  defp build(n, i, s), do: build(n - 1, i, <<s::binary, i::64>>)
  defp keys("literal"), do: @keys
  defp keys("append"), do: Enum.map(1..384, &build(16, &1, <<>>))
  defp keys("receive") do
    opts = [:binary, active: false, packet: :raw]
    {:ok, l} = :gen_tcp.listen(0, [{:ip, {127,0,0,1}} | opts])
    {:ok, port} = :inet.port(l)
    spawn_link(fn ->
      {:ok, a} = :gen_tcp.accept(l)
      :ok = :gen_tcp.send(a, @keys)
      :gen_tcp.close(a)
    end)
    {:ok, c} = :gen_tcp.connect({127,0,0,1}, port, opts)
    result = for _ <- 1..384 do
      {:ok, key} = :gen_tcp.recv(c, 128, 5000)
      key
    end
    :gen_tcp.close(c)
    :gen_tcp.close(l)
    result
  end
  def setup({op, n}) do
    [kind, test] = String.split(Atom.to_string(op), "_")
    fields = keys(kind)
    rows = for key <- fields, do: %{field: key, id: 1}
    test_fn = case test do
      "eq" -> fn key, target -> key == target end
      "match" -> fn <<id::64, _::binary>>, <<other::64, _::binary>> -> id == other end
      "lt" -> fn key, target -> key < target end
    end
    targets = Enum.take(@keys, 8)
    keep = fn row ->
      Enum.filter(targets, fn target -> test_fn.(row.field, target) end) != []
    end
    {div(n, 3072), rows, keep}
  end
  def run({reps, rows, keep}) do
    Enum.reduce(1..reps, 0, fn _, acc ->
      acc + length(Enum.filter(rows, keep))
    end)
  end

  def compare(n) do
    for kind <- [:literal_eq, :receive_eq, :append_eq, :append_match] do
      {_, rows, keep} = setup({kind, 3072})
      8 = run({1, rows, keep})
      :erlang.garbage_collect()
      answer = run({if(kind == :append_eq, do: n, else: 1), rows, keep})
      IO.puts("#{kind} #{answer}")
    end
    check_writer()
  end

  defp check_writer do
    x = build(16, 7, <<>>)
    y = build(16, 7, <<>>)
    true = same(x, y)
    longer = <<x::binary, 1::2048>>
    true = same(x, y)
    false = same(x, longer)
    true = same(binary_part(longer, 0, 128), y)
    parent = self()
    spawn_link(fn ->
      :erlang.garbage_collect()
      send(parent, {same(x, y), same(y, longer)})
    end)
    :erlang.garbage_collect()
    receive do
      {true, false} -> :ok
    after
      5000 -> raise "binary handoff failed"
    end
    <<7::64, _::binary>> = x
    true = same(x, y)
    true = same(<<x::binary, 1::2048>>, longer)
    IO.puts("writer ok")
  end

  defp same(x, y), do: x === y and x == y
end
