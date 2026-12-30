# Prometheus alert rules (YAML strings).
#
# Separated from services.ncl for readability.
# Each element is a complete YAML document.
let queue_critical_path_count = 100 in
let probe_slow_seconds = 2 in
let build_storage_minimum_available_ratio = 0.15 in
let thunderbolt_link_mtu_bytes = 65520 in
[
  m%"
    groups:
      - name: system_alerts
        interval: 30s
        rules:
          - alert: HighCPUUsage
            expr: 100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 80
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High CPU usage on {{ $labels.instance }}"
              description: "CPU usage is above 80% (current value: {{ $value }}%)"

          - alert: HighLoadAverage
            expr: node_load1 / count by (instance) (node_cpu_seconds_total{mode="system"}) > 2
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High load average on {{ $labels.instance }}"
              description: "Load average is {{ $value }} per CPU"

          - alert: LowMemory
            expr: node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes < 0.1
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Low memory available on {{ $labels.instance }}"
              description: "Less than 10% memory available ({{ $value | humanizePercentage }})"

          - alert: HighMemoryUsage
            expr: (1 - (node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)) * 100 > 90
            for: 10m
            labels:
              severity: critical
            annotations:
              summary: "Critical memory usage on {{ $labels.instance }}"
              description: "Memory usage is above 90% (current value: {{ $value }}%)"

          - alert: LowDiskSpace
            expr: node_filesystem_avail_bytes{fstype!~"tmpfs|fuse.lxcfs|overlay"} / node_filesystem_size_bytes < 0.1
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Low disk space on {{ $labels.instance }}"
              description: "Less than 10% disk space available on {{ $labels.mountpoint }} ({{ $value | humanizePercentage }})"

          - alert: DiskWillFillIn24Hours
            expr: predict_linear(node_filesystem_avail_bytes{fstype!~"tmpfs|fuse.lxcfs|overlay"}[6h], 24*3600) < 0
            for: 1h
            labels:
              severity: warning
            annotations:
              summary: "Disk will fill in 24 hours on {{ $labels.instance }}"
              description: "Filesystem {{ $labels.mountpoint }} will fill up within 24 hours at current write rate"

          - alert: HighDiskIO
            expr: rate(node_disk_io_time_seconds_total[5m]) > 0.9
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "High disk I/O on {{ $labels.instance }}"
              description: "Disk {{ $labels.device }} I/O utilization is above 90%"

          - alert: NetworkInterfaceDown
            expr: node_network_up{device!~"lo|docker.*|veth.*"} == 0
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Network interface down on {{ $labels.instance }}"
              description: "Network interface {{ $labels.device }} is down"

          - alert: ThunderboltLinkMtuChanged
            expr: node_network_mtu_bytes{device="br-tbt"} != %{thunderbolt_link_mtu_bytes}
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "USB4 link MTU changed on {{ $labels.instance }}"
              description: "br-tbt reports MTU {{ $value }} instead of the pinned frame size. The thunderbolt-net driver splits every packet into 4 KiB frames, so a lower MTU costs link throughput."

          - alert: HighNetworkTraffic
            expr: (rate(node_network_receive_bytes_total[5m]) + rate(node_network_transmit_bytes_total[5m])) / 1024 / 1024 > 100
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High network traffic on {{ $labels.instance }}"
              description: "Network traffic on {{ $labels.device }} is above 100 MB/s (current: {{ $value | humanize }}MB/s)"

          - alert: SystemdServiceFailed
            expr: node_systemd_unit_state{state="failed"} == 1
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Systemd service failed on {{ $labels.instance }}"
              description: "Service {{ $labels.name }} is in failed state"

          - alert: Niks3UploadQueueWaiting
            expr: onix_niks3_upload_queue_paths > 0
            for: 6h
            labels:
              severity: warning
            annotations:
              summary: "niks3 maintenance queue is waiting on {{ $labels.node }}"
              description: "{{ $value }} durable paths await an admitted maintenance drain"

          - alert: Niks3UploadQueueCritical
            expr: onix_niks3_upload_queue_paths > %{queue_critical_path_count}
            for: 30m
            labels:
              severity: critical
            annotations:
              summary: "niks3 maintenance queue is deep on {{ $labels.node }}"
              description: "{{ $value }} durable paths await maintenance"

          - alert: StorageCoordinationProbeFailed
            expr: probe_success{job="storage-coordination-health"} == 0
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "Storage or coordination endpoint failed"
              description: "{{ $labels.instance }} did not return an accepted response"

          - alert: StorageCoordinationProbeSlow
            expr: probe_duration_seconds{job="storage-coordination-health"} > %{probe_slow_seconds}
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Storage or coordination endpoint is slow"
              description: "{{ $labels.instance }} took {{ $value }} seconds"

          - alert: BuildStorageLowCapacity
            expr: node_filesystem_avail_bytes{mountpoint=~"/|/mnt/usb4-nvme|/datapool"} / node_filesystem_size_bytes < %{build_storage_minimum_available_ratio}
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Build storage capacity is low on {{ $labels.instance }}"
              description: "{{ $labels.mountpoint }} has {{ $value | humanizePercentage }} available"

          - alert: RadicleNodeNotActive
            expr: systemd_unit_state{name="radicle-node.service",state="active"} != 1
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Radicle node is not active on {{ $labels.instance }}"
              description: "The selective Radicle peer service left the active state"

          - alert: RadicleHttpdNotActive
            expr: systemd_unit_state{name="radicle-httpd.service",state="active"} != 1
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Radicle HTTP gateway is not active on {{ $labels.instance }}"
              description: "The loopback Radicle HTTP gateway left the active state"

          - alert: RadiclePolicyReconcileFailed
            expr: systemd_unit_state{name="radicle-policy-reconcile.service",state="failed"} == 1
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Radicle seeding policy reconciliation failed on {{ $labels.instance }}"
              description: "The node may not match the typed repository admission set"

          - alert: SystemNotHealthy
            expr: node_systemd_system_running == 0
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "System not healthy on {{ $labels.instance }}"
              description: "Systemd reports system is not in 'running' state"

          - alert: HighSystemdRestarts
            expr: changes(node_systemd_unit_start_time_seconds[1h]) > 5
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "Service restarting frequently on {{ $labels.instance }}"
              description: "Service {{ $labels.name }} has restarted {{ $value }} times in the last hour"

          - alert: InstanceDown
            expr: up == 0
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "Instance {{ $labels.instance }} is down"
              description: "Failed to scrape metrics from {{ $labels.instance }}"

          - alert: RebootRequired
            expr: node_reboot_required > 0
            for: 24h
            labels:
              severity: info
            annotations:
              summary: "Reboot required on {{ $labels.instance }}"
              description: "System requires a reboot (kernel updates or similar)"

          - alert: ClockSkew
            expr: abs(node_timex_offset_seconds) > 0.05
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "Clock skew detected on {{ $labels.instance }}"
              description: "Clock offset is {{ $value }} seconds"

          - alert: FileDescriptorsExhausted
            expr: node_filefd_allocated / node_filefd_maximum > 0.9
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "File descriptors exhausted on {{ $labels.instance }}"
              description: "File descriptor usage is above 90% ({{ $value | humanizePercentage }})"

          - alert: HighTemperature
            expr: node_hwmon_temp_celsius > 80
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High temperature on {{ $labels.instance }}"
              description: "Temperature sensor {{ $labels.sensor }}/{{ $labels.chip }} is {{ $value }}°C"

          - alert: CriticalTemperature
            expr: node_hwmon_temp_celsius > 95
            for: 1m
            labels:
              severity: critical
            annotations:
              summary: "Critical temperature on {{ $labels.instance }}"
              description: "Temperature sensor {{ $labels.sensor }}/{{ $labels.chip }} is {{ $value }}°C"

          - alert: HighPowerConsumption
            expr: node_rapl_package_joules_total > 100
            for: 10m
            labels:
              severity: info
            annotations:
              summary: "High power consumption on {{ $labels.instance }}"
              description: "CPU package {{ $labels.index }} consuming high power"

          - alert: BatteryLow
            expr: node_power_supply_capacity < 20 and node_power_supply_online == 0
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Low battery on {{ $labels.instance }}"
              description: "Battery level is {{ $value }}% and not charging"

          - alert: ThermalThrottling
            expr: rate(node_cpu_frequency_hertz[5m]) < 0
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "CPU thermal throttling on {{ $labels.instance }}"
              description: "CPU {{ $labels.cpu }} frequency is decreasing, indicating thermal throttling"

          - alert: VLLMServiceDown
            expr: up{job="vllm"} == 0
            for: 5m
            labels:
              severity: critical
            annotations:
              summary: "vLLM service down on {{ $labels.instance }}"
              description: "vLLM inference service is not responding"

          - alert: VLLMHighGPUCacheUsage
            expr: vllm_gpu_cache_usage_percent > 95
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "High GPU cache usage on {{ $labels.instance }}"
              description: "vLLM KV cache is at {{ $value }}% - may cause request rejections"

          - alert: VLLMHighRequestLatency
            expr: histogram_quantile(0.95, rate(vllm_e2e_request_latency_seconds_bucket[5m])) > 30
            for: 10m
            labels:
              severity: warning
            annotations:
              summary: "High vLLM request latency on {{ $labels.instance }}"
              description: "P95 request latency is {{ $value }}s"

          - alert: VLLMHighPendingRequests
            expr: vllm_num_requests_waiting > 10
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Many pending requests on {{ $labels.instance }}"
              description: "{{ $value }} requests waiting in queue"

          - alert: AMDGPUHighMemoryUsage
            expr: amd_gpu_memory_utilization_percent > 95
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High AMD GPU memory on {{ $labels.instance }}"
              description: "GPU memory utilization is {{ $value }}%"

          - alert: AMDGPUHighTemperature
            expr: amd_gpu_temperature_celsius > 85
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "High AMD GPU temperature on {{ $labels.instance }}"
              description: "GPU temperature is {{ $value }}C"

      - name: noble_ucm_alerts
        interval: 30s
        rules:
          - alert: NobleUcmSyncDown
            expr: noble_ucm_sync_up == 0
            for: 2m
            labels:
              severity: critical
            annotations:
              summary: "Noble UCM sync daemon down on {{ $labels.instance }}"
              description: "noble-ucm-daemon failed ucm-health checks (noble-ucm-sync/v1) for 2m on {{ $labels.instance }}"

          - alert: NobleUcmCacheSyncDown
            expr: noble_ucm_cache_sync_up == 0
            for: 5m
            labels:
              severity: warning
            annotations:
              summary: "Noble UCM proof-cache sync ALPN down on {{ $labels.instance }}"
              description: "noble-ucm-daemon failed ucm-health checks (noble-ucm-cache-sync/v1) for 5m on {{ $labels.instance }}"

          - alert: NobleUcmUnauthorizedPeerSpike
            expr: increase(noble_ucm_sync_rejected_unauthorized_peers_total[5m]) > 0
            for: 1m
            labels:
              severity: warning
            annotations:
              summary: "Unauthorized peer rejections on Noble UCM store ({{ $labels.instance }})"
              description: "noble-ucm-daemon rejected {{ $value }} unauthorized peer connection(s) over the last 5m on {{ $labels.instance }}"

          - alert: NobleExecdServiceDown
            expr: node_systemd_unit_state{name="noble-execd.service",state="active"} == 0
            for: 2m
            labels:
              severity: critical
            annotations:
              summary: "Noble Gate-17 execution daemon down on {{ $labels.instance }}"
              description: "noble-execd.service is not active for 2m on {{ $labels.instance }}"
  "%,
]
