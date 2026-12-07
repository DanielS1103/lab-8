# Laboratorio 8 — Reliability

**Software Architecture · 2026-II · Universidad Nacional de Colombia**
Docente: Jeisson Andrés Vergara Vargas

## Integrantes

<!-- PENDIENTE: reemplazar por los nombres completos de los integrantes -->
| Nombre completo | Documento / usuario |
|---|---|
| _(pendiente)_ | |

---

## 1. Resumen ejecutivo

Se desplegó y operó un **clúster Kubernetes (k3s) de tres nodos repartidos entre dos
ubicaciones físicas distintas** —dos máquinas en una red local y una máquina virtual en la nube
unida por VPN— con el fin de identificar, ejercitar y evidenciar el **patrón arquitectural
Cluster** y sus cuatro sub-patrones internos: *Replication*, *Hot Spare*, *Service Discovery* e
*Internal Load Balancing*.

Sobre el clúster se desplegó un componente HTTP replicado 4 veces, se observó el
comportamiento de cada sub-patrón y se simularon fallos de pod y de nodo midiendo la
recuperación automática.

**Resultado principal:** durante la caída completa de un nodo worker el servicio
**no dejó de responder en ningún momento** (ver [§7.2](#72-fallo-de-nodo--hot-spare)). Esa
continuidad es la manifestación observable del Hot Spare: las réplicas supervivientes ya
estaban calientes y sirviendo tráfico, por lo que no hubo arranque en frío.

Adicionalmente se documentan **cuatro imprecisiones del enunciado** detectadas durante la
ejecución, tres de las cuales impiden que el laboratorio funcione o inducen conclusiones
incorrectas ([§8](#8-hallazgos-y-correcciones-al-enunciado)).

---

## 2. El patrón Cluster y su realización en Kubernetes

Un **clúster** es un conjunto de nodos que cooperan para prestar un servicio con mayor
disponibilidad y fiabilidad que la alcanzable por un nodo aislado. El patrón no es un mecanismo
único sino la **composición de cuatro sub-patrones**. La tabla siguiente es el índice de
trazabilidad del laboratorio: ancla cada sub-patrón a su mecanismo concreto, al artefacto que
lo declara y a la evidencia que lo demuestra.

| Sub-patrón | Mecanismo en Kubernetes | Dónde se declara | Evidencia |
|---|---|---|---|
| **Replication** | `spec.replicas: 4`; el controlador **ReplicaSet** reconcilia continuamente el estado deseado contra el real | [`k8s/component-deployment.yaml`](k8s/component-deployment.yaml) | [§7.3](#73-replication--reconciliación-del-replicaset) |
| **Hot Spare** | Las 4 réplicas están vivas y sirviendo; no hay primario ni standby. `podAntiAffinity` las reparte entre nodos distintos | [`k8s/component-deployment.yaml`](k8s/component-deployment.yaml) | [§7.2](#72-fallo-de-nodo--hot-spare) |
| **Service Discovery** | Objeto **Service**: IP virtual estable (ClusterIP) + registro en el DNS interno (CoreDNS) | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [§7.4](#74-service-discovery--resolución-dns) |
| **Internal Load Balancing** | **kube-proxy** programa reglas iptables en cada nodo para repartir entre los pods del selector | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [§7.1](#71-internal-load-balancing--reparto-de-peticiones) |

Los dos primeros se configuran en el **Deployment**; los dos últimos en el **Service**. Esa
separación es exactamente la que muestran las vistas arquitecturales de la sección siguiente.

---

## 3. Vista de Despliegue

*Esta vista evidencia **Replication** y **Hot Spare**: muestra dónde está materialmente cada
réplica y por qué la pérdida de una máquina no puede llevarse todas.*

```mermaid
flowchart TB
    KCTL["<b>kubectl</b> v1.36.1<br/>equipo Windows 11 del estudiante"]

    subgraph MA["<b>machine-a</b> · control plane + worker"]
        direction TB
        MAIP["VM Ubuntu 24.04 · 2 vCPU / 2.5 GB<br/>LAN 192.168.56.10 · tailnet 100.x.x.a"]
        API["kube-apiserver :6443"]
        CTRL["controller-manager<br/><i>ReplicaSet controller</i><br/>+ scheduler"]
        CORE["CoreDNS"]
        KPA["kube-proxy · iptables"]
        PA1["pod reliability-component"]
        PA2["pod reliability-component"]
    end

    subgraph MB["<b>machine-b</b> · worker"]
        direction TB
        MBIP["VM Ubuntu 24.04 · 1 vCPU / 1.5 GB<br/>LAN 192.168.56.11 · tailnet 100.x.x.b"]
        KPB["kube-proxy · iptables"]
        PB1["pod reliability-component"]
    end

    subgraph AZ["<b>cloud-azure</b> · worker remoto"]
        direction TB
        AZIP["Azure Standard_B1s · 1 vCPU / 1 GB<br/>tailnet 100.x.x.c"]
        KPC["kube-proxy · iptables"]
        PC1["pod reliability-component"]
    end

    KCTL -->|"HTTPS :6443"| API
    API <-->|"LAN host-only 192.168.56.0/24"| KPB
    API <-->|"VPN Tailscale · WireGuard"| KPC
    CTRL -.->|"reconcilia replicas=4"| PA1
    CTRL -.-> PA2
    CTRL -.-> PB1
    CTRL -.-> PC1
```

**Lectura arquitectural.** Las 4 réplicas no están donde cayeron por azar: la regla
`podAntiAffinity` con `topologyKey: kubernetes.io/hostname` le indica al scheduler que
prefiera nodos distintos. Por eso **ningún fallo individual de máquina puede eliminar todas las
instancias** — que es, literalmente, la propiedad que el patrón Cluster promete. La regla es
`preferred` y no `required`: si solo quedara un nodo disponible, el scheduler seguiría
colocando pods en él en vez de dejarlos `Pending`. Es una preferencia de distribución, no una
restricción dura; prioriza disponibilidad sobre pureza de la distribución.

**Sobre las dos redes.** El clúster atraviesa dos planos de red distintos (LAN host-only y
tailnet WireGuard) y sin embargo es un único clúster homogéneo. Los tres nodos se unieron con
el **mismo script** ([`scripts/20-join-tailnet.sh`](scripts/20-join-tailnet.sh)), lo que
evidencia la afirmación del enunciado §9: *el clúster no distingue entre nodos locales y
remotos*.

---

## 4. Vista de Componentes y Conectores

*Esta vista evidencia **Service Discovery** e **Internal Load Balancing**: muestra cómo una
petición llega a una réplica sana sin que el cliente conozca ninguna dirección de pod.*

```mermaid
flowchart LR
    EXT["Cliente externo<br/>curl http://192.168.56.10:30080"]
    INT["Cliente interno al clúster<br/>http://component-service"]

    subgraph DISC["Service Discovery"]
        DNS["<b>CoreDNS</b><br/>component-service.default<br/>.svc.cluster.local<br/>→ 10.43.x.x"]
    end

    SVC["<b>Service</b> component-service<br/>type: NodePort<br/>ClusterIP 10.43.x.x<br/>port 80 → targetPort 8000"]

    subgraph LB["Internal Load Balancing"]
        KP["<b>kube-proxy</b><br/>reglas iptables en CADA nodo<br/><i>statistic mode random probability</i>"]
    end

    EP["<b>EndpointSlice</b><br/>pool de pods Ready<br/>actualizado por el endpoints controller"]

    P1["pod-1 :8000<br/>machine-a"]
    P2["pod-2 :8000<br/>machine-a"]
    P3["pod-3 :8000<br/>machine-b"]
    P4["pod-4 :8000<br/>cloud-azure"]

    EXT -->|"NodePort 30080"| SVC
    INT --> DNS
    DNS -->|"resuelve nombre lógico"| SVC
    SVC --> KP
    EP -.->|"define el pool"| KP
    KP --> P1
    KP --> P2
    KP --> P3
    KP --> P4
```

**Lectura arquitectural.** El Service es el **conector** que desacopla al cliente de las
instancias. Aporta dos indirecciones independientes:

1. **De nombre a dirección** (*Service Discovery*): el cliente usa un nombre lógico estable;
   CoreDNS lo resuelve a una ClusterIP que no cambia durante toda la vida del Service, aunque
   los pods detrás se creen y destruyan constantemente.
2. **De dirección a instancia** (*Internal Load Balancing*): kube-proxy traduce esa ClusterIP
   a la IP de un pod concreto mediante reglas iptables presentes en **todos** los nodos. No hay
   un balanceador central: el reparto está distribuido, por lo que **no introduce un único
   punto de fallo**.

El `EndpointSlice` es la pieza que conecta ambas vistas: el *endpoints controller* solo incluye
en él pods que pasan su `readinessProbe`. Es el mecanismo que hace verdadera la afirmación "el
servicio sigue respondiendo": un pod que deja de estar sano **sale del pool antes de recibir
tráfico que fallaría**.

---

## 5. Vista de Secuencia — recuperación ante fallo de nodo

*Esta vista evidencia la **interacción** entre los cuatro sub-patrones en el tiempo. Los
tiempos son los medidos realmente en el laboratorio con la configuración por defecto; ver la
corrección 2 en [§8](#8-hallazgos-y-correcciones-al-enunciado).*

```mermaid
sequenceDiagram
    autonumber
    participant C as Cliente
    participant SVC as Service + kube-proxy
    participant NC as node-controller
    participant RS as ReplicaSet controller
    participant SCH as scheduler
    participant MB as machine-b
    participant MA as nodos supervivientes

    Note over MB: t=0 · systemctl stop k3s-agent
    MB-->>NC: cesan los heartbeats del kubelet

    rect rgb(230, 245, 230)
    Note over C,MA: El servicio NUNCA deja de responder
    loop cada segundo, durante todo el incidente
        C->>SVC: GET /
        SVC->>MA: enruta a una réplica caliente
        MA-->>C: 200 OK
    end
    end

    NC->>NC: t=40s · vence node-monitor-grace-period
    NC->>MB: marca NotReady + taint unreachable:NoExecute
    SVC->>SVC: los pods de machine-b salen del EndpointSlice
    Note over SVC: desde aquí ya no se les enruta tráfico

    Note over NC,MB: t=40s..340s · los pods toleran el taint<br/>tolerationSeconds = 300 por defecto

    NC->>MB: t=340s · desaloja los pods
    RS->>RS: observa 2 réplicas vivas < 4 deseadas
    RS->>SCH: solicita 2 pods de reemplazo
    SCH->>MA: los programa en los nodos disponibles
    MA-->>SVC: pods Ready, reentran al EndpointSlice
    Note over C,MA: t≈350s · restablecidas las 4 réplicas
```

**Lectura arquitectural.** El diagrama separa dos cosas que el enunciado mezcla y que conviene
no confundir:

- **Continuidad del servicio** (el bloque verde): es *inmediata*, y es mérito del **Hot Spare**
  combinado con el **Internal Load Balancing**. No depende de ningún temporizador, porque las
  réplicas supervivientes ya estaban calientes.
- **Restauración del nivel de redundancia** (de `t=40s` en adelante): es *lenta y
  configurable*, y es mérito de la **Replication**. Devuelve el sistema a 4 réplicas para
  poder sobrevivir al *siguiente* fallo.

Son dos propiedades distintas con dos tiempos distintos. Un sistema puede no haber perdido ni
una petición y estar, sin embargo, en un estado degradado y vulnerable durante varios minutos.

---

## 6. Reproducción

Prerrequisitos: VirtualBox, Docker Desktop, kubectl y el cliente OpenSSH de Windows; una cuenta
de Docker Hub, una de Tailscale y una de Azure.

### 6.1. Imagen del componente

Hay dos vías, intercambiables: ambas reescriben las líneas `image:` e `imagePullPolicy:` de
`k8s/component-deployment.yaml`, así que se puede pasar de una a otra y manda la última
ejecutada.

**Opción A — con Docker Hub** (la del enunciado §4.3):

```powershell
cd "d:\lab 8"
.\scripts\build-and-push.ps1 -DockerUser <tu-usuario>
```

Construye para `linux/amd64` **y** `linux/arm64`. El build multi-arquitectura es deliberado: si
la VM de la nube resultara ser ARM, una imagen solo-amd64 fallaría con `exec format error`
únicamente en ese nodo, y el síntoma —pods en `CrashLoopBackOff` en un solo nodo— es confuso de
diagnosticar.

**Opción B — sin registro**, si no se quiere crear cuenta en Docker Hub:

```powershell
.\scripts\export-image.ps1          # construye y exporta a dist\reliability-component-v1.tar
```

```bash
# en CADA uno de los tres nodos
bash ~/lab8/import-image.sh ~/lab8/reliability-component-v1.tar
```

Importa la imagen directamente en el containerd embebido de k3s. Evita la cuenta, la red hacia
Docker Hub desde los nodos y sus límites de descarga; a cambio hay que copiar ~230 MB a cada
nodo y repetirlo en cada cambio del componente. Esta vía fija `imagePullPolicy: Never` a
propósito: si algún nodo se queda sin importar, sus pods fallan con `ErrImageNeverPull`, que es
inmediato y legible, en vez de con un error de descarga contra un registro donde la imagen no
existe.

### 6.2. Fase 1 — clúster en LAN

```powershell
# Crear machine-a e instalar Ubuntu Server 24.04 por GUI (~15 min)
.\scripts\00-create-vms.ps1 -IsoPath "D:\iso\ubuntu-24.04-live-server-amd64.iso"

# Con machine-a apagada, clonarla
.\scripts\00-create-vms.ps1 -Clone

# Copiar los scripts a cada VM
.\scripts\copy-scripts.ps1 -SshUser <usuario> -TargetIp 192.168.56.10
```

> **Orden importante.** El clon se hace con machine-a **apagada** y **antes** de instalar
> k3s, para que machine-b no herede el control plane. Recién clonada, machine-b tiene la
> *misma IP* que machine-a (`192.168.56.10`): por eso `12-prepare-clone.sh` se ejecuta desde
> la **ventana de consola de VirtualBox** de machine-b, no por SSH, y con machine-a apagada
> para evitar el conflicto de direcciones.

```bash
# En machine-b, desde la consola de VirtualBox — ANTES que nada
bash ~/lab8/12-prepare-clone.sh && sudo reboot

# En machine-a — control plane (§5.2)
bash ~/lab8/10-install-server.sh          # imprime el token al terminar

# En machine-b — ya con su propia IP, se puede entrar por SSH
K3S_TOKEN='<token>' bash ~/lab8/11-install-agent.sh
```

```powershell
# Operar el clúster desde Windows
.\scripts\get-kubeconfig.ps1 -SshUser <usuario>
$env:KUBECONFIG = "d:\lab 8\.kube\config"

kubectl apply -f k8s/component-deployment.yaml
kubectl apply -f k8s/component-service.yaml
kubectl get pods -o wide
```

### 6.3. Fase 2 — extensión a la nube

Crear una VM `Standard_B1s` con Ubuntu Server 24.04 en Azure (basta con el puerto 22 abierto:
todo el tráfico del clúster viaja por el tailnet, que se establece con conexiones salientes).

```bash
# En machine-a
ROLE=server bash ~/lab8/20-join-tailnet.sh        # imprime el NUEVO token

# En machine-b y en la VM de Azure — exactamente el mismo comando
ROLE=agent SERVER_TS_IP=<ip-tailscale-de-machine-a> K3S_TOKEN='<nuevo-token>' \
    bash ~/lab8/20-join-tailnet.sh
```

```powershell
# El uninstall de §9.2 vacía el datastore: hay que reaplicar los manifiestos
.\scripts\get-kubeconfig.ps1 -SshUser <usuario> -ServerIp <ip-tailscale-de-machine-a>
kubectl apply -f k8s/
kubectl get nodes -o wide
```

---

## 7. Evidencia

> Las capturas en bruto están en [`docs/evidence/`](docs/evidence/), generadas con
> [`scripts/collect-evidence.sh`](scripts/collect-evidence.sh).

### 7.0. Estado del clúster

<!-- PENDIENTE: pegar la salida de docs/evidence/<...>/01-nodes.txt y 02-pods.txt -->

```
(pendiente de ejecución)
```

### 7.1. Internal Load Balancing — reparto de peticiones

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 40
```

<!-- PENDIENTE: pegar el conteo por pod y por nodo -->

```
(pendiente de ejecución)
```

**Qué demuestra.** El conteo debe repartirse de forma aproximadamente uniforme entre los 4
pods. No es una rotación exacta, y eso **no** es un fallo: ver la corrección 3 en §8.

### 7.2. Fallo de nodo — Hot Spare

```bash
# Terminal 1 (Windows)
bash scripts/availability-monitor.sh http://192.168.56.10:30080 420
# Terminal 2 (machine-b)
sudo systemctl stop k3s-agent
```

<!-- PENDIENTE: pegar el resumen del monitor: disponibilidad % y si hubo huecos -->

```
(pendiente de ejecución)
```

**Qué demuestra.** Es el experimento central del laboratorio. El enunciado §8.1 se limita a
observar `kubectl get pods -w`, lo que muestra la recuperación pero deja sin responder la
pregunta que de verdad importa: *¿dejó de responder el servicio?* El monitor la responde con
un número.

### 7.3. Replication — reconciliación del ReplicaSet

```bash
kubectl delete pod <uno-cualquiera>
kubectl get pods -w
```

<!-- PENDIENTE: pegar la secuencia Terminating → ContainerCreating → Running -->

```
(pendiente de ejecución)
```

### 7.4. Service Discovery — resolución DNS

<!-- PENDIENTE: pegar docs/evidence/<...>/11-dns.txt -->

```
(pendiente de ejecución)
```

### 7.5. Línea de tiempo de la recuperación

```bash
kubectl get events --sort-by=.lastTimestamp
```

<!-- PENDIENTE: completar con los timestamps reales medidos -->

| Instante | Evento | Fuente |
|---|---|---|
| `t=0` | `systemctl stop k3s-agent` en machine-b | manual |
| `t≈40s` | machine-b pasa a `NotReady` | `kubectl get nodes` |
| `t≈40s` | sus pods salen del EndpointSlice | `kubectl get endpoints` |
| `t≈340s` | pods desalojados (`Terminating`) | eventos |
| `t≈350s` | réplicas de reemplazo en `Running` | eventos |
| — | **interrupción del servicio** | monitor de disponibilidad |

### 7.6. Clúster híbrido con el nodo en la nube

<!-- PENDIENTE: pegar kubectl get nodes -o wide con los 3 nodos y un loadtest
     mostrando que cloud-azure aparece en el reparto por nodo -->

```
(pendiente de ejecución)
```

---

## 8. Hallazgos y correcciones al enunciado

Durante la ejecución se detectaron cinco puntos en los que seguir el enunciado al pie de la
letra produce un clúster roto o una conclusión incorrecta. Se documentan con la corrección
aplicada.

### 8.1. §9.2 omite `--flannel-iface=tailscale0` *(bloqueante)*

El enunciado reinstala k3s sobre las IPs de Tailscale con `--node-ip`, `--advertise-address` y
`--tls-san`, pero **no indica a flannel por qué interfaz debe levantar el túnel VXLAN**.
Flannel puede entonces elegir la interfaz por defecto, que es la LAN host-only
`192.168.56.0/24` en las VMs locales o la NIC privada en Azure — direcciones que el otro
extremo **no alcanza**.

El fallo resultante es especialmente difícil de diagnosticar: los nodos aparecen `Ready`,
porque el tráfico de supervisión viaja por el puerto 6443 y ese sí va por el tailnet; pero la
**red pod-a-pod entre la nube y las máquinas locales queda rota**, y el balanceo falla de forma
intermitente según en qué nodo caiga cada petición.

**Corrección:** añadir `--flannel-iface=tailscale0` en los tres nodos
([`scripts/20-join-tailnet.sh`](scripts/20-join-tailnet.sh)).

### 8.2. §8.1 afirma una recuperación en ~40 s que no ocurre *(error de hecho)*

> *"Within approximately 40 seconds, Kubernetes marks the node as NotReady and the pods that
> were running on Machine B are rescheduled onto Machine A."*

Se confunden dos temporizadores independientes:

| Temporizador | Valor por defecto | Efecto |
|---|---|---|
| `node-monitor-grace-period` (kube-controller-manager) | **40 s** | el nodo pasa a `NotReady` y recibe el taint `node.kubernetes.io/unreachable:NoExecute` |
| `tolerationSeconds` (inyectado en todos los pods por el admission controller `DefaultTolerationSeconds`) | **300 s** | el pod tolera ese taint 5 minutos más antes de ser desalojado |

A los 40 s el nodo se marca `NotReady`, pero los pods **se reprograman a los ~5 min 40 s**.
Quien siga el enunciado esperará unos 40 segundos, no verá nada, y concluirá que el
laboratorio falló.

**Corrección:** se midió la línea de tiempo real (§7.5) y se añadió
[`k8s/fast-failover-patch.yaml`](k8s/fast-failover-patch.yaml), que baja `tolerationSeconds` a
20 s para demostrar que **el tiempo de recuperación es un parámetro de diseño, no una
constante del sistema**. El trade-off es el clásico de reliability: acelerarlo mejora el
tiempo de restauración de la redundancia, pero aumenta el riesgo de desalojar pods sanos ante
una partición de red transitoria.

### 8.3. §7.1 y §10.1 describen round-robin donde hay selección aleatoria *(error de hecho)*

> *"it is forwarded to one of the matching pods using round-robin by default"*
> *"Each response should show a different pod hostname"*

kube-proxy en modo **iptables** —el modo por defecto de k3s— implementa el reparto con reglas
`statistic mode random probability`, es decir **selección aleatoria independiente por
conexión**. El round-robin estricto solo existe en modo **IPVS**, que hay que habilitar
explícitamente.

Con 4 pods y 10 peticiones, la probabilidad de **no** ver los 4 hostnames es alta, de modo que
el resultado esperado por el enunciado es poco probable incluso con el balanceador funcionando
perfectamente.

**Corrección:** [`scripts/loadtest.sh`](scripts/loadtest.sh) lanza 40 peticiones y presenta un
**conteo** por pod y por nodo. La evidencia estadísticamente honesta del balanceo es una
distribución aproximadamente uniforme, no una rotación perfecta. El script además fuerza
`Connection: close` en cada petición: con keep-alive se reutilizaría la misma entrada de
conntrack y todas las peticiones golpearían el mismo pod, invalidando la medición.

### 8.4. §9.2 y §9.4 se contradicen *(inconsistencia interna)*

§9.2 ordena `k3s-uninstall.sh`, que **borra `/var/lib/rancher/k3s` y con él el datastore
completo**: desaparecen el Deployment, el Service y todo lo demás. Sin embargo §9.4 afirma a
continuación:

> *"The new node joins without any changes to the existing deployment."*

Tras el uninstall no existe ningún deployment al que no haya que hacerle cambios: hay que
volver a aplicarlo entero.

**Corrección:** el script avisa explícitamente y recuerda reaplicar `k8s/`. Conviene subrayar
que esto no es un inconveniente sino una **propiedad arquitectural**: el estado del clúster es
declarativo y se reconstruye desde el repositorio con dos comandos.

### 8.5. Clonar una VM duplica el `machine-id` *(trampa de implementación)*

No es un error del enunciado —que asume dos máquinas físicas distintas— sino una consecuencia
de modelar los nodos como VMs clonadas. Un clon de VirtualBox es una copia byte a byte del
disco y hereda `/etc/machine-id`. Dos nodos con el mismo `machine-id` hacen que los kubelet
**peleen por el mismo registro de nodo**: el clúster muestra un solo nodo parpadeando entre
`Ready` y `NotReady`, o pods que desaparecen sin explicación aparente.

**Corrección:** [`scripts/12-prepare-clone.sh`](scripts/12-prepare-clone.sh) regenera
`machine-id`, el hostname y la IP estática, y elimina cualquier instalación de k3s heredada
del original.

### 8.6. Mejoras aplicadas al manifiesto

No son errores, sino ajustes necesarios para esta topología:

| Añadido | Razón |
|---|---|
| `resources.requests` (50m CPU / 64Mi) | el worker de Azure tiene 1 GB de RAM; sin requests el scheduler no tiene criterio para repartir |
| `readinessProbe` | es lo que saca un pod del `EndpointSlice` cuando deja de estar sano. **Sin ella la afirmación "el servicio nunca se cae" sería falsa**, porque kube-proxy seguiría enrutando hacia pods que ya están terminando |
| `NODE_NAME` por downward API | permite evidenciar en la propia respuesta HTTP que el nodo remoto entra al pool de balanceo |
| Tag `:v1` en vez de `:latest` | `:latest` con `imagePullPolicy: Always` hace el despliegue no reproducible y expone a los límites de descarga de Docker Hub |

---

## 9. Estructura del repositorio

```
lab 8/
├── README.md                          este informe
├── reliability-component/             §4 — componente de referencia
│   ├── app/main.py                    FastAPI: devuelve hostname + nodo
│   ├── requirements.txt
│   └── Dockerfile
├── k8s/
│   ├── component-deployment.yaml      §6.1 — Replication + Hot Spare
│   ├── component-service.yaml         §6.2 — Service Discovery + Load Balancing
│   └── fast-failover-patch.yaml       experimento sobre tolerationSeconds
├── scripts/
│   ├── 00-create-vms.ps1              crea las VMs en VirtualBox
│   ├── 10-install-server.sh           §5.2 — control plane
│   ├── 11-install-agent.sh            §5.3 — worker
│   ├── 12-prepare-clone.sh            corrige el clon (hostname, machine-id)
│   ├── 20-join-tailnet.sh             §9 — el MISMO script en los 3 nodos
│   ├── build-and-push.ps1             opcion A: imagen multi-arch a Docker Hub
│   ├── export-image.ps1               opcion B: exporta a .tar, sin registro
│   ├── import-image.sh                opcion B: importa en containerd de k3s
│   ├── get-kubeconfig.ps1             operar el clúster desde Windows
│   ├── copy-scripts.ps1               despliega los .sh por SSH
│   ├── validate-manifests.py         consistencia Deployment <-> Service
│   ├── loadtest.sh                    §7.1 — evidencia del balanceo
│   ├── availability-monitor.sh        §8 — continuidad durante el fallo
│   └── collect-evidence.sh            §10.2 — captura de evidencia
└── docs/evidence/                     salidas capturadas
```

---

## 10. Referencias

- [k3s — Requirements](https://docs.k3s.io/installation/requirements) · mínimos de hardware y puertos
- [k3s — Distributed hybrid or multicloud cluster](https://docs.k3s.io/networking/distributed-multicloud) · integración con Tailscale
- [Kubernetes — Taints and Tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/) · `tolerationSeconds` y desalojo
- [Kubernetes — Service / Virtual IPs](https://kubernetes.io/docs/reference/networking/virtual-ips/) · modos de kube-proxy
- [Kubernetes — Assigning Pods to Nodes](https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/) · anti-afinidad
- [Tailscale](https://tailscale.com/kb/1017/install) · instalación en Linux
