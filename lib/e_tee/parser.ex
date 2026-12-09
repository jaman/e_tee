defmodule ETee.Parser do
  @moduledoc """
  A byte-stream state machine over the DEC ANSI / ECMA-48 grammar.

  `parse/2` takes whatever bytes arrived and returns the parser and the events those
  bytes completed. All partial state — a half-read parameter list, an unterminated
  OSC payload, a truncated UTF-8 character — is carried in the returned parser, so a
  sequence chopped across reads parses exactly as it would have whole. The incomplete
  UTF-8 tail is the only case where raw bytes are held rather than classified.

  Events:

    * `{:print, text}` — a run of printable text, always valid UTF-8
    * `{:execute, byte}` — a C0 control
    * `{:csi, final, params, intermediates, private}` — params are semicolon-separated,
      each a list of colon-separated subparameters, with omitted numbers as `nil`
    * `{:esc, final, intermediates}`
    * `{:osc, payload}` — the payload between the introducer and its terminator

  Device control, SOS, PM and APC strings are consumed up to their terminator and
  discarded.
  """

  defstruct state: :ground,
            params: [],
            subparams: [],
            digits: nil,
            intermediates: [],
            private: nil,
            osc: [],
            utf8: <<>>

  @type event ::
          {:print, String.t()}
          | {:execute, byte()}
          | {:csi, byte(), [[non_neg_integer() | nil]], [byte()], byte() | nil}
          | {:esc, byte(), [byte()]}
          | {:osc, String.t()}

  @type t :: %__MODULE__{}

  @param_limit 65_535
  @osc_limit 8192
  @replacement "�"

  @doc "A parser in the ground state."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc """
  Feed bytes to the parser.

  Returns the updated parser and the events completed by these bytes, in order.
  """
  @spec parse(t(), binary()) :: {t(), [event()]}
  def parse(%__MODULE__{} = parser, <<>>), do: {parser, []}

  def parse(%__MODULE__{utf8: <<>>} = parser, input) when is_binary(input) do
    {parser, events} = run(parser, input, [])
    {parser, :lists.reverse(events)}
  end

  def parse(%__MODULE__{utf8: held} = parser, input) when is_binary(input) do
    parse(%{parser | utf8: <<>>}, held <> input)
  end

  defp run(parser, <<>>, events), do: {parser, events}

  defp run(%__MODULE__{state: :ground} = parser, input, events) do
    case scan_printable(input, 0) do
      0 ->
        <<byte, rest::binary>> = input
        ground_control(parser, byte, rest, events)

      length ->
        <<run::binary-size(^length), rest::binary>> = input
        {text, held} = split_incomplete_utf8(run, rest)
        events = if text == <<>>, do: events, else: [{:print, sanitize(text)} | events]
        run(%{parser | utf8: held}, rest, events)
    end
  end

  defp run(%__MODULE__{state: state} = parser, <<byte, rest::binary>>, events) do
    {parser, events} = step(state, parser, byte, events)
    run(parser, rest, events)
  end

  defp ground_control(parser, 0x1B, rest, events) do
    run(reset_sequence(parser), rest, events)
  end

  defp ground_control(parser, 0x7F, rest, events), do: run(parser, rest, events)

  defp ground_control(parser, byte, rest, events) do
    run(parser, rest, [{:execute, byte} | events])
  end

  defp step(:escape, parser, byte, events) do
    case byte do
      ?[ -> {%{parser | state: :csi_entry}, events}
      ?] -> {%{parser | state: :osc, osc: []}, events}
      ?P -> {%{parser | state: :string}, events}
      ?X -> {%{parser | state: :string}, events}
      ?^ -> {%{parser | state: :string}, events}
      ?_ -> {%{parser | state: :string}, events}
      0x1B -> {reset_sequence(parser), events}
      b when b >= 0x20 and b <= 0x2F -> {add_intermediate(parser, b), events}
      b when b >= 0x30 and b <= 0x7E -> {ground(parser), [esc_event(parser, b) | events]}
      b when b < 0x20 -> {parser, [{:execute, b} | events]}
      _ -> {ground(parser), events}
    end
  end

  defp step(:csi_entry, parser, byte, events), do: csi_byte(parser, byte, events, true)
  defp step(:csi_param, parser, byte, events), do: csi_byte(parser, byte, events, false)

  defp step(:csi_intermediate, parser, byte, events) do
    cond do
      byte >= 0x20 and byte <= 0x2F -> {add_intermediate(parser, byte), events}
      byte >= 0x40 and byte <= 0x7E -> {ground(parser), [csi_event(parser, byte) | events]}
      byte == 0x1B -> {reset_sequence(parser), events}
      byte < 0x20 -> {parser, [{:execute, byte} | events]}
      true -> {%{parser | state: :csi_ignore}, events}
    end
  end

  defp step(:csi_ignore, parser, byte, events) do
    cond do
      byte == 0x1B -> {reset_sequence(parser), events}
      byte >= 0x40 and byte <= 0x7E -> {ground(parser), events}
      byte < 0x20 -> {parser, [{:execute, byte} | events]}
      true -> {parser, events}
    end
  end

  defp step(:osc, parser, byte, events) do
    cond do
      byte == 0x07 -> {ground(parser), [osc_event(parser) | events]}
      byte == 0x9C -> {ground(parser), [osc_event(parser) | events]}
      byte == 0x1B -> {%{parser | state: :osc_escape}, events}
      true -> {append_osc(parser, byte), events}
    end
  end

  defp step(:osc_escape, parser, byte, events) do
    case byte do
      ?\\ -> {ground(parser), [osc_event(parser) | events]}
      _ -> {reset_sequence(parser), events}
    end
  end

  defp step(:string, parser, byte, events) do
    case byte do
      0x07 -> {ground(parser), events}
      0x9C -> {ground(parser), events}
      0x1B -> {%{parser | state: :string_escape}, events}
      _ -> {parser, events}
    end
  end

  defp step(:string_escape, parser, byte, events) do
    case byte do
      ?\\ -> {ground(parser), events}
      _ -> {%{parser | state: :string}, events}
    end
  end

  defp csi_byte(parser, byte, events, entry?) do
    cond do
      byte >= 0x30 and byte <= 0x39 ->
        {%{parser | state: :csi_param, digits: accumulate(parser.digits, byte)}, events}

      byte == ?; ->
        {%{next_param(parser) | state: :csi_param}, events}

      byte == ?: ->
        {%{next_subparam(parser) | state: :csi_param}, events}

      entry? and byte >= 0x3C and byte <= 0x3F ->
        {%{parser | state: :csi_param, private: byte}, events}

      byte >= 0x20 and byte <= 0x2F ->
        {%{add_intermediate(parser, byte) | state: :csi_intermediate}, events}

      byte >= 0x40 and byte <= 0x7E ->
        {ground(parser), [csi_event(parser, byte) | events]}

      byte == 0x1B ->
        {reset_sequence(parser), events}

      byte < 0x20 ->
        {parser, [{:execute, byte} | events]}

      true ->
        {%{parser | state: :csi_ignore}, events}
    end
  end

  defp accumulate(nil, byte), do: byte - ?0
  defp accumulate(value, byte), do: min(value * 10 + (byte - ?0), @param_limit)

  defp next_subparam(parser) do
    %{parser | subparams: [parser.digits | parser.subparams], digits: nil}
  end

  defp next_param(parser) do
    finished = :lists.reverse([parser.digits | parser.subparams])
    %{parser | params: [finished | parser.params], subparams: [], digits: nil}
  end

  defp collect_params(%__MODULE__{params: [], subparams: [], digits: nil}), do: []

  defp collect_params(parser) do
    parser
    |> next_param()
    |> Map.fetch!(:params)
    |> :lists.reverse()
  end

  defp add_intermediate(parser, byte) do
    %{
      parser
      | state: intermediate_state(parser.state),
        intermediates: [byte | parser.intermediates]
    }
  end

  defp intermediate_state(:escape), do: :escape
  defp intermediate_state(_), do: :csi_intermediate

  defp append_osc(%__MODULE__{osc: osc} = parser, byte) do
    if length(osc) >= @osc_limit, do: parser, else: %{parser | osc: [byte | osc]}
  end

  defp csi_event(parser, final) do
    {:csi, final, collect_params(parser), :lists.reverse(parser.intermediates), parser.private}
  end

  defp esc_event(parser, final) do
    {:esc, final, :lists.reverse(parser.intermediates)}
  end

  defp osc_event(parser) do
    {:osc, parser.osc |> :lists.reverse() |> :erlang.list_to_binary() |> sanitize()}
  end

  defp ground(parser) do
    %{
      parser
      | state: :ground,
        params: [],
        subparams: [],
        digits: nil,
        intermediates: [],
        private: nil,
        osc: []
    }
  end

  defp reset_sequence(parser), do: %{ground(parser) | state: :escape}

  defp scan_printable(<<byte, rest::binary>>, length) when byte >= 0x20 and byte != 0x7F do
    scan_printable(rest, length + 1)
  end

  defp scan_printable(_input, length), do: length

  defp split_incomplete_utf8(run, <<>>) do
    held = incomplete_tail(run, byte_size(run))

    case held do
      0 -> {run, <<>>}
      n -> {binary_part(run, 0, byte_size(run) - n), binary_part(run, byte_size(run) - n, n)}
    end
  end

  defp split_incomplete_utf8(run, _rest), do: {run, <<>>}

  defp incomplete_tail(_run, 0), do: 0

  defp incomplete_tail(run, size) do
    Enum.reduce_while(1..min(3, size), 0, fn back, _acc ->
      case :binary.at(run, size - back) do
        byte when byte < 0x80 -> {:halt, 0}
        byte when byte < 0xC0 -> {:cont, 0}
        byte -> {:halt, if(sequence_length(byte) > back, do: back, else: 0)}
      end
    end)
  end

  defp sequence_length(byte) when byte >= 0xF0, do: 4
  defp sequence_length(byte) when byte >= 0xE0, do: 3
  defp sequence_length(byte) when byte >= 0xC0, do: 2
  defp sequence_length(_byte), do: 1

  defp sanitize(text) do
    if String.valid?(text), do: text, else: scrub(text, [])
  end

  defp scrub(<<>>, acc), do: acc |> :lists.reverse() |> IO.iodata_to_binary()

  defp scrub(<<codepoint::utf8, rest::binary>>, acc) do
    scrub(rest, [<<codepoint::utf8>> | acc])
  end

  defp scrub(<<_byte, rest::binary>>, acc), do: scrub(rest, [@replacement | acc])
end
