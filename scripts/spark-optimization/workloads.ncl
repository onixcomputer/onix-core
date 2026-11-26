# Isolated benchmark policy; never imported by machine/model configuration.
# target_prompt_tokens is a target, NOT a measured token count. Sized run cases
# require --tokenize: <=5 calibration queries/case, +/-5% target tolerance, checked
# again against final usage. Zero means a short prompt without a size claim.
# Plans are offline and nominal; byte construction heuristics are not token counts.
{
  schema_version | Number = 1,
  repetitions | Number = 3,
  concurrency | Array Number = [1, 2, 4],
  cache_cases | Array String = ["cold", "warm"],
  workloads
    | Array {
      id | String,
      kind | String,
      target_prompt_tokens | Number,
      max_tokens | Number,
    }
    = [
      { id = "arithmetic", kind = "arithmetic", target_prompt_tokens = 0, max_tokens = 128 },
      { id = "code", kind = "code", target_prompt_tokens = 0, max_tokens = 256 },
      { id = "tool", kind = "tool", target_prompt_tokens = 0, max_tokens = 256 },
      { id = "retrieval-2k", kind = "retrieval", target_prompt_tokens = 2048, max_tokens = 128 },
      { id = "retrieval-32k", kind = "retrieval", target_prompt_tokens = 32768, max_tokens = 128 },
      { id = "retrieval-128k", kind = "retrieval", target_prompt_tokens = 131072, max_tokens = 128 },
    ],
}
