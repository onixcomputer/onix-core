# Pre-admitted Zero-Nixpkgs Base Package Catalog Lock for `aspen2` (`x86_64-linux`).
#
# Conforms strictly to `OnixResearch/onixos` `lib/catalog.ncl` (`CatalogLock`
# schema_version = 1, single-architecture `system = 'X86_64Linux`).
#
# Every package store path below is verified `HTTP/1.1 200 OK` on `aspen1`
# Harmonia (`http://100.100.103.95:5000`), pinned with:
#   - `blake3`: 64-char lowercase hex BLAKE3 digest of the canonical NAR stream
#     (`nix-store --dump <store_path> | b3sum --no-names`)
#   - `nar_hash`: SRI SHA-256 NAR digest matching Harmonia `.narinfo`
#   - `source_rev`: immutable 40-char git SHA (or `nixpkgs/<rev>` from `flake.lock`)
#
# Validate directly against `OnixResearch/onixos` `lib/catalog.ncl`:
#   let catalog = import "<onixos>/lib/catalog.ncl" in
#   (import "onixos/host/aspen2-catalog.lock.ncl") | catalog.CatalogLock
{
  schema_version = 1,
  system = 'X86_64Linux,
  packages = {
    aspen-vault = {
      store_path = "/nix/store/yp05za4z4rpj03k0dir3q6raqvn4pb1z-aspen-vault-0.1.0-834723235",
      blake3 = "bccfa1ba017dfc89f697944a0a186fa7ba7003db30b6b1a4df8f87cfbdb506c9",
      system = 'X86_64Linux,
      source_rev = "834723235d09493f91980fbf51747d6975b34f9f",
      nar_hash = "sha256-hos0l3/thjkNi3RRWTHPvDZFarDz61z3KwxhBmcVDck=",
      outputs = ["out"],
    },
    borgbackup = {
      store_path = "/nix/store/3vh7qj5b1r19c8rkbsvjhi0ja18vvk57-borgbackup-1.4.5",
      blake3 = "3b04ce6ce50a71aabb4ba676ae2de874145db05a1056007a2a41f3fabc1636a5",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-12oHg/iL4vhKroKr9iqq4dWkgtNK94e9mu5gV40aAfk=",
      outputs = ["out"],
    },
    coreutils = {
      store_path = "/nix/store/cb987zkxvsv0490753ilrvn5yk7ylgxi-coreutils-9.12",
      blake3 = "30016961a15518e1ec5efd01d5a55cc399365955e546b85c51823f60c1efc064",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-vyNum46RMANg8ZnC3M5f2spLTLTnpR8NuZLxeh6TtFU=",
      outputs = ["out"],
    },
    fuse3 = {
      store_path = "/nix/store/ybqyxhapc08wpypw8adgf2s29anl65qa-fuse-3.18.2-bin",
      blake3 = "8aa82152da89f110043d08d21236e9aff9287503d65f8501700956ca46290858",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-dd/goU5Wi8ea6DTsR+zgKLoR4aoimRWFbKzuODy2oDk=",
      outputs = ["out"],
    },
    kiln = {
      store_path = "/nix/store/qmilfaxfwbl4s6kljw6mg3lyvmfycj4k-kiln",
      blake3 = "70ab4e7a2868aa32617ac12b2888d48e4252728b7ea3d05709b4214ef3f6f4cc",
      system = 'X86_64Linux,
      source_rev = "8c9338e5c10a0e16ee3042d11583ccccf6efe7e9",
      nar_hash = "sha256-uu52Hst69z2+jfjpaE6XV4Nc8oR1xHVX17lHsSdGQhM=",
      outputs = ["out"],
    },
    kiln-fleet = {
      store_path = "/nix/store/mwpks0d9z8x8wf0kg8ds3kd8bz5hzl1s-kiln-fleet-0.1.0-cda5e6fb",
      blake3 = "7ac1306114b837d246983933621069b893c91b2667533b2216e0c8efb9457e97",
      system = 'X86_64Linux,
      source_rev = "cda5e6fb398e30b966720276197fe361c04dbd06",
      nar_hash = "sha256-2rDNvXniJH5l8PMLDu82sVg73XwjKBPCOblzTP6dYB4=",
      outputs = ["out"],
    },
    loki = {
      store_path = "/nix/store/rwmy8bax4jcf91xj5rb7rpsjp676dnzg-grafana-loki-3.7.8",
      blake3 = "fb36e2ba971f34c2a1627c7ad8577a85263612774580a2b09d3f4abb9f8a2378",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-yXRHvPK0k8xIy3L87h5w2+m7a4fghzplBCmS+6filH4=",
      outputs = ["out"],
    },
    mantle = {
      store_path = "/nix/store/pjybs0vk76qnxhbql66dnlrwf5slmk6a-mantle-0.1.0",
      blake3 = "b387dbb5277148c5ef33b7dbea638cfb1beaa8eb558a4167c29afac67e94922f",
      system = 'X86_64Linux,
      source_rev = "8d7c6f5699ab7606a908f676e26aa56425b4ceac",
      nar_hash = "sha256-SKXOs98N9fLi6iF2zD/ARYQHZ2NtJBt/sLvplSCHfvw=",
      outputs = ["out"],
    },
    mesh-llm = {
      store_path = "/nix/store/an15lipfjrvw2z9i26aw6lx63vnm7aa7-mesh-llm-0.72.2",
      blake3 = "439fceeac597c634dd39f1bc2aabcd97768786f6d292973986460f4df7e5552c",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-T1zvlozaSXFj5sMPHKkjx+LIJUpvkpvoBWH/s0Kme7Q=",
      outputs = ["out"],
    },
    molten = {
      store_path = "/nix/store/51rbsd27wn72nyxlcpzhi8zkaf4jgh2x-molten-0.1.0-1c27ddbda",
      blake3 = "d97708ec9bbca940d5edec80cc6945af2640c7881a54fe8e61a8c298b406e356",
      system = 'X86_64Linux,
      source_rev = "1c27ddbda7c3b5c3fb30cef2d54ade4f7fb5321b",
      nar_hash = "sha256-3bymQ+7K0YrgBlCWjTp6ept8FdRZfboDIfg/JPdxrBM=",
      outputs = ["out"],
    },
    nickel = {
      store_path = "/nix/store/7qj9lvz6jj7pnwhfgp258k5yg2drjq93-nickel-1.17.0",
      blake3 = "976f7489b66911132d35fc222be396626d0f2969dd93ec31d10aa946fa820c0b",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-XHeiIUxbs2tnqo1tvnKp95rmzB0VdFeific8SMNdfzA=",
      outputs = ["out"],
    },
    nushell = {
      store_path = "/nix/store/6b4d726srsg3qf769lvs5dls80ll4fa7-nushell-0.116.1",
      blake3 = "10948c195387fc3f223f92a8a94eaa185dfea40627e802e528ab8eba071f1055",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-USDUTEq3KHM/qhm5aqlVHbuas755mKqS63giq6BdBA8=",
      outputs = ["out"],
    },
    onix = {
      store_path = "/nix/store/fc7bbp8lnz399s7h6c0jn7i31h9gc9sb-onix-0.1.0-alpha.1-530a7a95",
      blake3 = "e82ef4d62cef7676ce83f411726e03b0282fa300ba68af5e8c4b4086de5645c1",
      system = 'X86_64Linux,
      source_rev = "530a7a9542b9f471f6656206cc9071dd5119f1b4",
      nar_hash = "sha256-sAt2wD5KjNdfm1LMXhLjMQm8JBOfse5ZhOsXXnNrtWE=",
      outputs = ["out"],
    },
    onix-core-grafana = {
      store_path = "/nix/store/3cd69s50p6pb3h3qfh0b7sz891ql5r2f-grafana-13.2.4-with-email-templates",
      blake3 = "743dc1135280a1332da5f1f298db454d1c4360e376cb57cfefc455d603dc671d",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-RyQdO8eG85+QsjafFSzx8SVspwKQLUDoGlNLiPAhEcA=",
      outputs = ["out"],
    },
    onix-creds-agent = {
      store_path = "/nix/store/5rdfb0j9lizdxj2smh7an4gc4xnjpig5-onix-creds-agent-0.1.0-9fdd26c1",
      blake3 = "25795673d8b65c20078ba2900b0428b904365c8d7dcc9458dfadaf19183184de",
      system = 'X86_64Linux,
      source_rev = "9fdd26c1dc9a8adc54ba610b3a49e7bdb6ac2c4a",
      nar_hash = "sha256-rQV3zriJf4QvIJjvJS6dZVzyTVaF1TVn6O1tHMb0UNw=",
      outputs = ["out"],
    },
    openssh = {
      store_path = "/nix/store/cy1kp9s0vklml5di3hddw0x4k38bixv6-openssh-10.6p1",
      blake3 = "a87303cd73fe1787b72c688e9cc56d0fc809df8592a4601ed3099ed9ff5dcfaa",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-Gv/giyqCcvrSYQUADRMeqS+vK4rVa+yrbTUm5lsQCs8=",
      outputs = ["out"],
    },
    prometheus = {
      store_path = "/nix/store/mjbxjhas7z2ancmadn4f5k3n6ymlqhpn-prometheus-3.15.0",
      blake3 = "63bc131e8293a14d1a3d1943a485c1ba6e14eb0194c4bc13eed3c76b4c540511",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-rB5BxaK6Nu1/DVquOFNTM8ka24UI1AA8eCjq7uphcW8=",
      outputs = ["out"],
    },
    systemd = {
      store_path = "/nix/store/kzfnrdcqz08ky2m2dvad2lwahlfb4c96-systemd-262",
      blake3 = "abd1d115fb3bfd04de2e1f9bc7905bafb78d03d0b485ad569cd9ab34936c923c",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-9vdmyec/oAyBD2S7V8oUvLD9ADgQmXTlcKWIaaFgw+Q=",
      outputs = ["out"],
    },
    tailscale = {
      store_path = "/nix/store/6y1ggw25afqqclv4x62is94f27hdj38x-tailscale-1.104.1",
      blake3 = "cd34c9acaab3bde8bc0835c179803702ba2bb1e082cab727eb1e8e00639aa716",
      system = 'X86_64Linux,
      source_rev = "nixpkgs/2fbfb1d73d239d2402a8fe03963e37aab15abe8b",
      nar_hash = "sha256-Db3JPzK1a4ykbXPBFifABze+ICa5momccp3jQ6vXTUQ=",
      outputs = ["out"],
    },
  },
}
