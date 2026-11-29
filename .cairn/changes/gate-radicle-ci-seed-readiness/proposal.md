# Gate Radicle CI on pinned-seed readiness

The aspen1 restoration fetch started before its configured production seed listened. Its initial connection reset; the original fetch remained pending until the existing two-minute systemd deadline. Later scheduled fetches succeeded.

Require a bounded explicit native connection to the configured seed before the existing fetch. Preserve RID, NID/address, replica count, fetch timeout, authority and outer service deadline. Code change only: no deployment, live synchronization, publication or production identity access.
