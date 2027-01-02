# Dashboard requirements

What the dashboards show and how they're filtered, so an alert or a question leads straight to the right view. They build on the telemetry requirements, especially TEL-014, TEL-018 and TEL-019.

## DSH-001 Dashboards as code
The telemetry system shall load every dashboard from code under source control, which is the only place dashboards are changed.
- Verify: restart Grafana with no saved state; every dashboard comes back as defined in code, and none holds anything secret or private.
- Status: proposed

## DSH-002 Only tailored dashboards
The telemetry system shall provide only the dashboards these requirements define.
- Verify: list Grafana's dashboards; each one meets a requirement here.
- Status: proposed

## DSH-003 Fast dashboards
The telemetry system shall draw every panel of a dashboard, with all subjects picked, within 2 s for the last 24 hours and within 5 s for the last 7 days.
- Verify: open each dashboard with all subjects picked over each range, and again after changing a dropdown; time until every panel is drawn.
- Status: proposed

## DSH-004 Hosts dashboard
The telemetry system shall provide a hosts dashboard, for one host or all of them, showing resource use, hardware health, unit state and restarts, and logs.
- Verify: pick one host and then all; every panel shows data, or shows clearly that there's none.
- Status: proposed

## DSH-005 Devices dashboards
The telemetry system shall provide devices dashboards, shared between devices that report the same things and separate for a device that reports little in common with the others. Each shows its devices' resource use, hardware health, state and logs, as far as they report them.
- Verify: open each devices dashboard for each of its devices, and for all of them where it covers more than one; every panel shows data, or shows clearly that there's none.
- Status: proposed

## DSH-006 Cluster dashboard
The telemetry system shall provide a cluster dashboard, for the whole cluster or one node, showing capacity, requests and use, node state, workloads, Jobs, and the cluster's own logs.
- Verify: pick all nodes and then one; every panel shows data, or shows clearly that there's none.
- Status: proposed

## DSH-007 Services dashboard
The telemetry system shall provide a services dashboard, for one service or all of a tier, showing resource use, volumes, backups, Jobs and logs, wherever the service runs.
- Verify: pick a cluster service, a host service, and the platform tier; every panel shows data, or shows clearly that there's none. With all services picked, every backed-up volume is listed, and overdue and paused ones stand out.
- Status: proposed

## DSH-008 From alert to context
When an alert fires about a host, device, node or service, the telemetry system shall include in its notification a link to the dashboard filtered to that subject and to the time the alert fired.
- Verify: fire a test alert for each kind of subject; the link in its notification opens the matching dashboard, filtered to that subject, at the time it fired.
- Status: proposed
