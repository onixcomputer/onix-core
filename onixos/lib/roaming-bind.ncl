# Pure Nushell helpers for roaming OnixOS hosts (e.g. laptops such as `aspen3`)
# whose static home-LAN IPv4 address may not be assigned while traveling on
# Wi-Fi or offline. Prefers the configured static IPv4 if assigned on any local
# interface; otherwise selects the first active non-loopback, non-tailscale,
# non-bridge/container RFC1918 IPv4 address, falling back to `127.0.0.1`.
let _resolve_ipv4_fn = fun iproute2_pkg =>
  m%"
    def resolve_roaming_ipv4 [preferred: string] {
      let raw = (^%{iproute2_pkg}/bin/ip -4 -o addr show | complete)
      if $raw.exit_code != 0 {
        return "127.0.0.1"
      }
      let addrs = ($raw.stdout | lines | each {|line|
        let cols = ($line | str trim | split row -r '\s+')
        if ($cols | length) >= 4 {
          let iface = ($cols | get 1)
          let ip = (($cols | get 3) | split row "/" | first)
          { iface: $iface, ip: $ip }
        } else {
          null
        }
      } | compact)
      if ($addrs | any {|a| $a.ip == $preferred }) {
        return $preferred
      }
      let candidates = ($addrs | where {|a|
        ((not ($a.iface in ["lo", "tailscale0", "docker0"])) and (not ($a.iface | str starts-with "br-")) and (not ($a.iface | str starts-with "veth")) and (not ($a.iface | str starts-with "virbr")) and (($a.ip | str starts-with "192.168.") or ($a.ip | str starts-with "10.") or ($a.ip =~ '^172\.(1[6-9]|2[0-9]|3[0-1])\.')))
      })
      if ($candidates | is-not-empty) {
        $candidates | first | get ip
      } else {
        "127.0.0.1"
      }
    }
  "%
in
{
  resolve_ipv4_fn = _resolve_ipv4_fn,

  # Launcher script that wraps `<bin> <args...>` and rewrites `<flag> <ip>:<port>`
  # to `<flag> <resolved-ip>:<port>` when `<ip>` is not locally assigned.
  socket_flag_launcher_nu = fun nushell_pkg iproute2_pkg flag_name =>
    "#!%{nushell_pkg}/bin/nu\n"
    ++ _resolve_ipv4_fn iproute2_pkg
    ++ "\n"
    ++ m%"
      def --wrapped main [bin: string, ...args: string] {
        mut out: list<string> = []
        mut i = 0
        let n = ($args | length)
        while $i < $n {
          let arg = ($args | get $i)
          if ($arg == "%{flag_name}") and (($i + 1) < $n) {
            let spec = ($args | get ($i + 1))
            let parts = ($spec | split row ":")
            if ($parts | length) == 2 {
              let resolved = (resolve_roaming_ipv4 ($parts | get 0))
              $out = ($out | append $arg | append $"($resolved):($parts | get 1)")
            } else {
              $out = ($out | append $arg | append $spec)
            }
            $i = $i + 2
          } else {
            $out = ($out | append $arg)
            $i = $i + 1
          }
        }
        exec $bin ...$out
      }
    "%,
}
