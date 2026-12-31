let sc = import "../settings-contracts.ncl" in
let default_packages = ["pi", "openspec", "hermes-agent"] in
{
  role_positive =
    sc.validate_fields
      "llm-agents:default"
      "llm-agents-role-positive"
      {
        # The shared llm-client CLI set from inventory/services/services.ncl.
        packages = default_packages,
        onixStackIntegration = true,
        onixStackEnforcement = "hybrid",
        onixAutoRewrite = false,
        onixCompactionThresholdBytes = 122880,
        mnemedIroh = false,
      },
  role_negative =
    sc.validate_fields
      "llm-agents:default"
      "llm-agents-role-negative"
      {
        packages = "hermes-agent",
        onixStackEnforcement = "invalid-mode",
      },
}
