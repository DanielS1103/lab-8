# Evidencia — fase2-hibrido

- **Capturado:** 20261208-182114Z (UTC)
- **Cliente:** `kubectl`

## Nodos del cluster

```
$ kubectl get nodes -o wide

NAME          STATUS   ROLES           AGE   VERSION        INTERNAL-IP     EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION              CONTAINER-RUNTIME
cloud-azure   Ready    <none>          29m   v1.37.3+k3s1   100.113.21.69   <none>        Ubuntu 24.04.5 LTS   7.0.0-1020-azure (arm64)    containerd://2.3.7-k3s1
machine-a     Ready    control-plane   17h   v1.37.3+k3s1   192.168.56.10   <none>        Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)   containerd://2.3.7-k3s1
machine-b     Ready    <none>          17h   v1.37.3+k3s1   192.168.56.11   <none>        Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)   containerd://2.3.7-k3s1
```

## Distribucion de pods entre nodos

```
$ kubectl get pods -o wide

NAME                                    READY   STATUS    RESTARTS   AGE     IP           NODE          NOMINATED NODE   READINESS GATES
component-deployment-6d8c7d657b-9ffl8   1/1     Running   0          4m20s   10.42.0.39   machine-a     <none>           <none>
component-deployment-6d8c7d657b-gvbkh   1/1     Running   0          4m20s   10.42.0.38   machine-a     <none>           <none>
component-deployment-6d8c7d657b-kjgv5   1/1     Running   0          4m20s   10.42.1.29   machine-b     <none>           <none>
component-deployment-6d8c7d657b-xq656   1/1     Running   0          4m20s   10.42.2.9    cloud-azure   <none>           <none>
```

## Endpoints del Service (pool del balanceador interno)

```
$ kubectl get endpoints component-service

Warning: v1 Endpoints is deprecated in v1.33+; use discovery.k8s.io/v1 EndpointSlice
NAME                ENDPOINTS                                                     AGE
component-service   10.42.0.38:8000,10.42.0.39:8000,10.42.1.29:8000 + 1 more...   17h
```

## Resolucion DNS del nombre logico (Service Discovery)

```
$ kubectl run dns-probe --image=busybox:1.36 --restart=Never --rm -it -- nslookup component-service

All commands and output from this session will be recorded in container logs, including credentials and sensitive information passed through the command prompt.
If you don't see a command prompt, try pressing enter.
pod "dns-probe" deleted from default namespace
pod default/dns-probe terminated (Error)

--- FQDN completo ---
Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159


All commands and output from this session will be recorded in container logs, including credentials and sensitive information passed through the command prompt.
If you don't see a command prompt, try pressing enter.
warning: couldn't attach to pod/dns-probe, falling back to streaming logs: Internal error occurred: Internal error occurred: error attaching to container: failed to load task: no running task found: not found
Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159


pod "dns-probe" deleted from default namespace
```
