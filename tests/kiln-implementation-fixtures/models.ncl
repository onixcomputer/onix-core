# The native OMP profile is emitted as YAML from this reviewed Nickel source.
{
  providers."kiln-scripted"
    | {
      api | String,
      auth | [| 'none |],
      baseUrl | String,
      models | Array { id | String, name | String, api | String },
    }
    = {
      api = "openai-completions",
      auth = 'none,
      baseUrl = "http://127.0.0.1:18700/v1",
      models = [{ id = "scripted-v1", name = "Kiln explicitly scripted local model", api = "openai-completions" }],
    },
}
