% gamma runs its etcd cluster without spare members: losing one loses the cluster.
sys_quorum_policy('cluster:etcd', all).
