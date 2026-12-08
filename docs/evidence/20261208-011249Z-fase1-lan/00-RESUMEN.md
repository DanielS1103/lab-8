# Evidencia — fase1-lan

- **Capturado:** 20261208-011249Z (UTC)
- **Cliente:** `kubectl`

## Nodos del cluster

```
$ kubectl get nodes -o wide

NAME        STATUS   ROLES           AGE     VERSION        INTERNAL-IP     EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION              CONTAINER-RUNTIME
machine-a   Ready    control-plane   30m     v1.37.3+k3s1   192.168.56.10   <none>        Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)   containerd://2.3.7-k3s1
machine-b   Ready    <none>          4m39s   v1.37.3+k3s1   192.168.56.11   <none>        Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)   containerd://2.3.7-k3s1
```

## Distribucion de pods entre nodos

```
$ kubectl get pods -o wide

NAME                                    READY   STATUS    RESTARTS   AGE    IP           NODE        NOMINATED NODE   READINESS GATES
component-deployment-6f8df78b6f-b5q9m   1/1     Running   0          3m6s   10.42.0.9    machine-a   <none>           <none>
component-deployment-6f8df78b6f-l6x65   1/1     Running   0          3m8s   10.42.1.2    machine-b   <none>           <none>
component-deployment-6f8df78b6f-n74hl   1/1     Running   0          3m6s   10.42.1.3    machine-b   <none>           <none>
component-deployment-6f8df78b6f-srrwd   1/1     Running   0          3m6s   10.42.0.10   machine-a   <none>           <none>
```

## Endpoints del Service (pool del balanceador interno)

```
$ kubectl get endpoints component-service

Warning: v1 Endpoints is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice
NAME                ENDPOINTS                                                   AGE
component-service   10.42.0.10:8000,10.42.0.9:8000,10.42.1.2:8000 + 1 more...   3m6s
```

## Resolucion DNS del nombre logico (Service Discovery)

```
$ kubectl run dns-probe --image=busybox:1.36 --restart=Never --rm -it -- nslookup component-service

Server:		10.43.0.10
Address:	10.43.0.10:53


** server can't find component-service.svc.cluster.local: NXDOMAIN

Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159

** server can't find component-service.cluster.local: NXDOMAIN

** server can't find component-service.svc.cluster.local: NXDOMAIN

** server can't find component-service.cluster.local: NXDOMAIN

All commands and output from this session will be recorded in container logs, including credentials and sensitive information passed through the command prompt.
If you don't see a command prompt, try pressing enter.
warning: couldn't attach to pod/dns-probe, falling back to streaming logs: Internal error occurred: Internal error occurred: error attaching to container: failed to load task: no running task found: not found
Server:		10.43.0.10
Address:	10.43.0.10:53


** server can't find component-service.svc.cluster.local: NXDOMAIN

Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159

** server can't find component-service.cluster.local: NXDOMAIN

** server can't find component-service.svc.cluster.local: NXDOMAIN

** server can't find component-service.cluster.local: NXDOMAIN

pod "dns-probe" deleted from default namespace
pod default/dns-probe terminated (Error)

--- FQDN completo ---
Server:		10.43.0.10
Address:	10.43.0.10:53


Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159

All commands and output from this session will be recorded in container logs, including credentials and sensitive information passed through the command prompt.
If you don't see a command prompt, try pressing enter.
pod "dns-probe" deleted from default namespace
```
