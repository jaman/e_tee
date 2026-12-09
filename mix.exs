defmodule ETee.MixProject do
  use Mix.Project

  @version "0.1.1"
  @description "A terminal emulator in pure Elixir: bytes in, cell grid out."
  @source_url "https://github.com/jaman/e_tee"

  def project do
    [
      app: :e_tee,
      version: @version,
      elixir: "~> 1.18",
      description: @description,
      start_permanent: Mix.env() == :prod,
      elixirc_options: [warnings_as_errors: true],
      package: package(),
      docs: docs(),
      deps: deps(),
      source_url: @source_url,
      plumb: [readme: :exact]
    ]
  end

  def application do
    [extra_applications: []]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs .formatter.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "ETee",
      source_ref: "v#{@version}",
      extras: ["README.md", "CHANGELOG.md"],
      groups_for_modules: [
        Emulation: [ETee.Emulator, ETee.Parser],
        Screen: [ETee.Grid, ETee.Cell, ETee.Style, ETee.Color, ETee.Scrollback],
        Text: [ETee.CharacterWidth]
      ]
    ]
  end

  defp deps do
    [
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:plumb, "~> 0.2", only: :dev, runtime: false}
    ]
  end
end
