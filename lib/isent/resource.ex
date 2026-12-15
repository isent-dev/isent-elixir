defmodule Isent.Resource do
  @moduledoc false
  # Defines the functions of an API operation:
  #
  #   * `name(path_args..., [params], [opts])` with the default client, and
  #     `name(%Isent.Client{}, path_args..., [params], [opts])` with an explicit one, returning
  #     `{:ok, data} | {:error, %Isent.Error{}}`;
  #   * `name!` with the same arities, returning the data or raising the error;
  #   * for paginated lists, `stream` with the same arities, returning a lazy `Stream` of items.
  #
  # Spec keys: `:id` (operationId), `:method`, `:path` (with `{placeholders}`), `:args` (path arguments, in order),
  # `:input` (`:none`, `:body` (required), `:optional_body` or `:query`), `:body_type` (`:map` or `:list`),
  # `:idempotent`, `:stream` (the stream function's name), `:prepare` (how `Isent.Request` prepares the body before
  # sending it, one of `:email`, `:batch` or `:simulation`), `:as` (a struct module the data becomes, for
  # responses holding a secret: see `Isent.SecretData`), `:response` (`:json` by default, or `:binary`) and `:doc`.

  defmacro __using__(_opts) do
    quote do
      import Isent.Resource, only: [operation: 2]
    end
  end

  @doc false
  @spec unwrap!(Isent.result()) :: Isent.data() | Isent.Response.t()
  def unwrap!({:ok, data}), do: data
  def unwrap!({:error, %Isent.Error{} = error}), do: raise(error)

  @doc false
  defmacro operation(name, spec) do
    spec = Keyword.update(spec, :as, nil, &Macro.expand(&1, __CALLER__))
    op = build(name, spec, __CALLER__.module)
    functions(op) ++ bangs(op) ++ streams(op)
  end

  ## The operation, as compile-time data

  defp build(name, spec, module) do
    input = Keyword.get(spec, :input, :none)
    args = Keyword.get(spec, :args, [])
    params = {Macro.var(:params, __MODULE__), params_type(Keyword.get(spec, :body_type, :map))}
    opts = {Macro.var(:opts, __MODULE__), quote(do: Isent.opts())}
    path_vars = Enum.map(args, &Macro.var(&1, __MODULE__))
    required = Enum.map(path_vars, &{&1, quote(do: String.t())}) ++ if(input == :body, do: [params], else: [])
    optional = if(input in [:optional_body, :query], do: [params], else: []) ++ [opts]

    %{
      name: name,
      module: module,
      id: Keyword.fetch!(spec, :id),
      method: Keyword.fetch!(spec, :method),
      path: Keyword.fetch!(spec, :path),
      args: args,
      doc: Keyword.fetch!(spec, :doc),
      stream: Keyword.get(spec, :stream),
      path_vars: path_vars,
      primary: length(required),
      forms: forms(required, optional),
      params_default: if(input == :query, do: Macro.escape(%{}), else: nil),
      request:
        Macro.escape(%{
          method: Keyword.fetch!(spec, :method),
          path: Keyword.fetch!(spec, :path),
          idempotent: Keyword.get(spec, :idempotent, false),
          input: request_input(input),
          response: Keyword.get(spec, :response, :json),
          prepare: Keyword.get(spec, :prepare),
          as: Keyword.get(spec, :as)
        })
    }
  end

  defp request_input(:none), do: :none
  defp request_input(:query), do: :query
  defp request_input(_body), do: :body

  defp params_type(:list), do: quote(do: [Isent.params()])
  defp params_type(:map), do: quote(do: Isent.params())

  # For each arity, the clauses that have it: `{:client, vars}` (explicit client) and/or `{:default, vars}`, where
  # vars are `{var, type}` pairs.
  defp forms(required, optional) do
    r = length(required)
    o = length(optional)
    client = {Macro.var(:client, __MODULE__), quote(do: Isent.Client.t())}

    for arity <- r..(r + o + 1) do
      with_client = if arity > r, do: [{:client, [client | required] ++ Enum.take(optional, arity - r - 1)}], else: []
      default = if arity <= r + o, do: [{:default, required ++ Enum.take(optional, arity - r)}], else: []
      {arity, with_client ++ default}
    end
  end

  ## Generated functions

  defp functions(op) do
    for {arity, clauses} <- op.forms do
      define(op.name, clauses, Isent.Request, :call, op, quote(do: Isent.result()), function_doc(op, arity))
    end
  end

  defp bangs(op) do
    for {arity, clauses} <- op.forms do
      vars = Macro.generate_arguments(arity, __MODULE__)
      bang = :"#{op.name}!"
      doc = "Like `#{op.name}/#{arity}`, but returns the data (or the `Isent.Response`) and raises an `Isent.Error`."

      quote do
        @doc unquote(doc)
        @spec unquote(bang)(unquote_splicing(merged_types(clauses))) :: Isent.data() | Isent.Response.t()
        def unquote(bang)(unquote_splicing(vars)), do: Isent.Resource.unwrap!(unquote(op.name)(unquote_splicing(vars)))
      end
    end
  end

  defp streams(%{stream: nil}), do: []

  defp streams(op) do
    for {arity, clauses} <- op.forms do
      define(op.stream, clauses, Isent.Request, :stream, op, quote(do: Enumerable.t()), stream_doc(op, arity))
    end
  end

  defp define(name, clauses, module, function, op, return, doc) do
    defs = Enum.map(clauses, &clause(name, &1, module, function, op))

    quote do
      @doc unquote(doc)
      @spec unquote(name)(unquote_splicing(merged_types(clauses))) :: unquote(return)
      unquote_splicing(defs)
    end
  end

  defp clause(name, {kind, vars}, module, function, op) do
    vars = Enum.map(vars, &elem(&1, 0))
    bound = Map.new(vars, fn {var_name, _, _} = var -> {var_name, var} end)

    patterns =
      case {kind, vars} do
        {:client, [client | rest]} -> [quote(do: %Isent.Client{} = unquote(client)) | rest]
        {:default, vars} -> vars
      end

    body =
      quote do
        unquote(module).unquote(function)(
          unquote(Map.get(bound, :client, quote(do: Isent.Client.default()))),
          unquote(op.request),
          unquote(op.path_vars),
          unquote(Map.get(bound, :params, op.params_default)),
          unquote(Map.get(bound, :opts, []))
        )
      end

    case bound do
      %{opts: opts} ->
        quote do: def(unquote(name)(unquote_splicing(patterns)) when is_list(unquote(opts)), do: unquote(body))

      _ ->
        quote do: def(unquote(name)(unquote_splicing(patterns)), do: unquote(body))
    end
  end

  defp merged_types(clauses) do
    clauses
    |> Enum.map(fn {_kind, vars} -> Enum.map(vars, &elem(&1, 1)) end)
    |> Enum.zip_with(fn types -> types |> Enum.uniq_by(&Macro.to_string/1) |> union() end)
  end

  defp union([type]), do: type
  defp union([type | rest]), do: {:|, [], [type, union(rest)]}

  ## Docs

  defp function_doc(%{primary: arity} = op, arity) do
    """
    #{String.trim_trailing(op.doc)}

    `#{op.method |> Atom.to_string() |> String.upcase()} #{op.path}` (`#{op.id}`)

    Pass an `Isent.Client` as the first argument to use it instead of the default client, and per-request options
    (`t:Isent.opts/0`) as the last argument. `#{op.name}!` returns the data or raises.
    """
  end

  defp function_doc(op, _arity), do: "See `#{op.name}/#{op.primary}`."

  defp stream_doc(%{primary: arity} = op, arity) do
    example_args = Enum.map(op.args, &"#{&1}, ") ++ ["limit: 100"]

    """
    Every item of `#{op.name}`, as a lazy `Stream` that fetches the next page (`after` the last id) only when you
    need it. Raises an `Isent.Error` if a page fails.

        #{inspect(op.module)}.#{op.stream}(#{example_args})
        |> Stream.take(500)
        |> Enum.to_list()

    Takes the same arguments as `#{op.name}`; `limit` sets the page size, `after` where to start.
    """
  end

  defp stream_doc(op, _arity), do: "See `#{op.stream}/#{op.primary}`."
end
