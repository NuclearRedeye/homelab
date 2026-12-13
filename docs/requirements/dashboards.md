# Dashboard requirements

What the dashboards show and how they're filtered, so an alert or a question leads straight to the right view. They build on the telemetry requirements, especially TEL-014, TEL-018 and TEL-019.

## DSH-001 Host and device dashboards
The telemetry system shall provide one dashboard for hosts and one for devices, each showing resource use, hardware health and logs for one machine or all of them.
- Verify: on each, pick one machine and then all; every panel shows data.
- Status: proposed

## DSH-002 Cluster dashboard
The telemetry system shall provide a cluster dashboard, for the whole cluster or one node, showing capacity, requests and use, node state, workloads, Jobs, and the cluster's own logs.
- Verify: pick all nodes and then one; every panel shows data.
- Status: proposed

## DSH-003 Services dashboard
The telemetry system shall provide a services dashboard, for one service or all of a tier, showing resource use, volumes, backups, Jobs and logs, wherever the service runs.
- Verify: pick a cluster service, a host service, and the platform tier; every panel shows data.
- Status: proposed

## DSH-004 From alert to context
When an alert fires about a host, device, node or service, the telemetry system shall include a link to the dashboard filtered to that subject.
- Verify: fire a test alert for each kind of subject; its link opens the matching dashboard filtered to it.
- Status: proposed
