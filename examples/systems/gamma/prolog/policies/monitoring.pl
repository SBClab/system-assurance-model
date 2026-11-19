% gamma requires monitoring of its hosts and clusters only; services are probed
% through their cluster.
sys_requires_monitoring(E) :- sys_monitored_type(T), kb_entity(E, T).

sys_monitored_type(host).
sys_monitored_type(cluster).
