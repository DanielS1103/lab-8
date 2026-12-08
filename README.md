# Laboratorio 8 — Reliability

**Software Architecture · 2026-II · Universidad Nacional de Colombia**
Docente: Jeisson Andrés Vergara Vargas

## Integrantes

**Daniel Acosta**

---

## 1. Resumen ejecutivo

Se desplegó y operó un **clúster Kubernetes (k3s)** con el fin de identificar, ejercitar y
evidenciar el **patrón arquitectural Cluster** y sus cuatro sub-patrones internos:
*Replication*, *Hot Spare*, *Service Discovery* e *Internal Load Balancing*.

El laboratorio se planteó en dos fases. La **Fase 1 —dos nodos sobre una LAN privada— está
completa y es la que sustenta toda la evidencia de este informe**. La **Fase 2** (§9 del
enunciado, marcada allí como opcional) extiende el clúster con un tercer nodo en Azure unido
por VPN; está íntegramente preparada —scripts e imagen multi-arquitectura incluidos— pero
**pendiente de ejecución** a falta de las cuentas de Azure y Tailscale
([§7.6](#76-clúster-híbrido-con-el-nodo-en-la-nube)).

Sobre el clúster se desplegó un componente HTTP replicado 4 veces, se observó el
comportamiento de cada sub-patrón y se simularon fallos de pod y de nodo midiendo la
recuperación automática.

**Resultado principal.** Durante la caída completa de un nodo worker —que alojaba la mitad de
las réplicas— el servicio **no perdió ni una sola petición: 356 de 356 respondidas, 100 % de
disponibilidad** ([§7.2](#72-fallo-de-nodo--hot-spare)). Esa continuidad es la manifestación
observable del Hot Spare: las réplicas supervivientes ya estaban calientes y sirviendo
tráfico, por lo que no hubo arranque en frío.

**Resultado secundario, y el más instructivo.** La continuidad del servicio y la restauración
de la redundancia son **dos propiedades distintas con dos tiempos distintos**. La primera fue
inmediata; la segunda tardó **5 min 48 s** medidos ([§7.5](#75-línea-de-tiempo-de-la-recuperación)),
no los ~40 s que afirma el enunciado. Durante casi seis minutos el sistema respondió
perfectamente mientras estaba degradado y era vulnerable a un segundo fallo. Se repitió el
experimento con `tolerationSeconds: 20` para mostrar que ese tiempo es un **parámetro de
diseño ajustable**, no una constante del sistema.

Adicionalmente se documentan las **imprecisiones del enunciado** detectadas durante la
ejecución —tres de ellas impiden que el laboratorio funcione o inducen conclusiones
incorrectas— y las **trampas del entorno** que hubo que resolver para montarlo sobre Windows +
VirtualBox ([§8](#8-hallazgos-y-correcciones-al-enunciado)).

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
| **Hot Spare** | Las 4 réplicas están vivas y sirviendo; no hay primario ni standby. `podAntiAffinity` las reparte entre nodos distintos | [`k8s/component-deployment.yaml`](k8s/component-deployment.yaml) | [§7.2](#72-fallo-de-nodo--hot-spare) y [§7.2 bis](#72-bis-caída-real-de-la-máquina) |
| **Service Discovery** | Objeto **Service**: IP virtual estable (ClusterIP) + registro en el DNS interno (CoreDNS) | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [§7.4](#74-service-discovery--resolución-dns) |
| **Internal Load Balancing** | **kube-proxy** programa reglas iptables en cada nodo para repartir entre los pods del selector | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [§7.1](#71-internal-load-balancing--reparto-de-peticiones) |

Los dos primeros se configuran en el **Deployment**; los dos últimos en el **Service**. Esa
separación es exactamente la que muestran las vistas arquitecturales de la sección siguiente.

---

## 3. Vista de Despliegue

*Esta vista evidencia **Replication** y **Hot Spare**: muestra dónde está materialmente cada
réplica y por qué la pérdida de una máquina no puede llevarse todas.*

> El nodo `cloud-azure` y el plano del tailnet corresponden a la **Fase 2**, preparada pero
> aún no ejecutada ([§7.6](#76-clúster-híbrido-con-el-nodo-en-la-nube)). Se incluyen en la
> vista porque son la topología objetivo del diseño; toda la evidencia de §7 proviene de la
> Fase 1, con `machine-a` y `machine-b`.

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
    P4["pod-4 :8000<br/>cloud-azure (fase 2)"]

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

    NC->>NC: t=47s · vence node-monitor-grace-period
    NC->>MB: marca NotReady + taint unreachable:NoExecute
    SVC->>SVC: los pods de machine-b salen del EndpointSlice
    Note over SVC: desde aquí ya no se les enruta tráfico

    Note over NC,MB: t=48s..348s · los pods toleran el taint<br/>tolerationSeconds = 300 por defecto

    NC->>MB: t=348s · desaloja los pods
    RS->>RS: observa 2 réplicas vivas < 4 deseadas
    RS->>SCH: solicita 2 pods de reemplazo
    SCH->>MA: los programa en los nodos disponibles
    MA-->>SVC: pods Ready, reentran al EndpointSlice
    Note over C,MA: t=350s · restablecidas las 4 réplicas
```

**Lectura arquitectural.** El diagrama separa dos cosas que el enunciado mezcla y que conviene
no confundir:

- **Continuidad del servicio** (el bloque verde): es *inmediata*, y es mérito del **Hot Spare**
  combinado con el **Internal Load Balancing**. No depende de ningún temporizador, porque las
  réplicas supervivientes ya estaban calientes.
- **Restauración del nivel de redundancia** (de `t=47s` en adelante): es *lenta y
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
.\scripts\build-and-push.ps1          # el usuario se deduce de la sesion de Docker
```

Construye para `linux/amd64` **y** `linux/arm64`. El build multi-arquitectura no es exceso de
celo: **Azure for Students incluye en sus horas gratuitas la B2pts v2, que es ARM**, así que es
perfectamente posible acabar con un nodo aarch64. Una imagen solo-amd64 fallaría allí con
`exec format error`, y el síntoma —pods en `CrashLoopBackOff` en un único nodo mientras el
resto del clúster va bien— es de los más confusos de diagnosticar.

No hace falta pasar el usuario: el script lo obtiene del **helper de credenciales** de Docker.
Mirar solo `auths` en `~/.docker/config.json` no sirve, porque Docker Desktop guarda las
credenciales en el Administrador de credenciales de Windows (`"credsStore": "desktop"`) y ese
campo queda vacío aunque la sesión exista; y `docker info --format '{{.Username}}'` tampoco,
porque ese campo ya no existe en el struct de info de Docker 29.

**Opción B — sin registro**, si no se quiere crear cuenta en Docker Hub:

```powershell
.\scripts\export-image.ps1          # construye y exporta a dist\reliability-component-v1.tar
```

```bash
# en CADA uno de los tres nodos
bash ~/lab8/import-image.sh ~/lab8/reliability-component-v1.tar
```

Importa la imagen directamente en el containerd embebido de k3s. Evita la cuenta, la red hacia
Docker Hub desde los nodos y sus límites de descarga; a cambio hay que copiar ~53 MB a cada
nodo y repetirlo en cada cambio del componente. Esta vía fija `imagePullPolicy: Never` a
propósito: si algún nodo se queda sin importar, sus pods fallan con `ErrImageNeverPull`, que es
inmediato y legible, en vez de con un error de descarga contra un registro donde la imagen no
existe.

> **Trampa que cuesta horas.** El build de la opción B pasa
> `--provenance=false --sbom=false --platform linux/amd64`, y no es cosmético. Por defecto
> BuildKit adjunta atestaciones de procedencia y SBOM, y para alojarlas envuelve la imagen en
> un **índice OCI multi-plataforma** que incluye una entrada falsa con plataforma
> `unknown/unknown`. Un registro resuelve ese índice sin problema —por eso la opción A no se
> ve afectada—, pero `k3s ctr images import` no extrae de él un manifiesto utilizable: la
> importación informa de éxito y aun así los pods no arrancan. Se verificó inspeccionando el
> `index.json` del `.tar` antes y después: con las atestaciones había 2 manifiestos y 14
> blobs; sin ellas queda 1 manifiesto `linux/amd64` y 11 blobs.

### 6.2. Fase 1 — clúster en LAN

Cada VM lleva **dos NICs**: NIC1 en NAT (salida a internet para `apt` y `get.k3s.io`, con un
reenvío `127.0.0.1:222x → :22` para entrar por SSH) y NIC2 en host-only, que es la LAN del
clúster. Se eligió host-only en lugar de *bridged* porque puentear sobre Wi-Fi falla con
bastantes drivers inalámbricos.

```powershell
# Crear machine-a e instalar Ubuntu Server 24.04 sin intervencion (~15 min)
.\scripts\00-create-vms.ps1 -Unattended -IsoPath "D:\iso\ubuntu-24.04.5-live-server-amd64.iso"
```

> **Dos señales falsas de "ya terminó".** (a) El puerto 2222 del host acepta conexiones desde
> el instante en que arranca la VM, porque VirtualBox reserva el puerto reenviado aunque no
> haya nada escuchando dentro. (b) Durante la instalación ese puerto llega a devolver un
> **banner SSH válido**: es el `sshd` del *instalador en vivo*, no el del sistema instalado.
> La señal fiable es el **cambio de la clave de host** (ver §8.9).

Con la VM ya instalada se le instala la clave del laboratorio una sola vez; a partir de ahí
todo es sin contraseña, que es lo que permite automatizar el resto:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/lab8_ed25519 -N ''
ssh-copy-id -i ~/.ssh/lab8_ed25519.pub -p 2222 lab8@127.0.0.1

# sudo sin contrasena dentro de la VM (comodidad de laboratorio, no de produccion)
ssh -i ~/.ssh/lab8_ed25519 -p 2222 lab8@127.0.0.1 \
  'echo lab8 | sudo -S sh -c "echo \"lab8 ALL=(ALL) NOPASSWD:ALL\" > /etc/sudoers.d/90-lab8; chmod 440 /etc/sudoers.d/90-lab8"'
```

```powershell
.\scripts\copy-scripts.ps1 -SshUser lab8 -TargetIp 127.0.0.1 -IdentityFile "$HOME\.ssh\lab8_ed25519"
```

```bash
# En machine-a — IP fija en la LAN interna y, despues, el control plane (§5.2)
sudo bash ~/lab8/13-configure-network.sh 192.168.56.10
sudo bash ~/lab8/10-install-server.sh          # imprime el token al terminar
```

Ahora se clona. **machine-a debe estar apagada.** El clon arrastra la instalación de k3s del
original, el mismo `/etc/machine-id`, el mismo hostname, la misma IP host-only y las mismas
claves de host de SSH; [`12-prepare-clone.sh`](scripts/12-prepare-clone.sh) corrige las cinco
cosas:

```powershell
.\scripts\00-create-vms.ps1 -Clone      # machine-b, con SSH reenviado al puerto 2223
```

```bash
# En machine-b, por el reenvio NAT (puerto 2223), que es independiente de la LAN.
# Recien clonada todavia tiene la IP de machine-a, asi que se arranca con machine-a APAGADA.
sudo bash ~/lab8/12-prepare-clone.sh && sudo reboot

# Ya con machine-a encendida de nuevo:
sudo K3S_TOKEN='<token>' bash ~/lab8/11-install-agent.sh
```

```powershell
# Operar el cluster desde Windows
.\scripts\get-kubeconfig.ps1 -SshUser lab8 -IdentityFile "$HOME\.ssh\lab8_ed25519"
$env:KUBECONFIG = "d:\lab 8\.kube\config"

kubectl apply -f k8s/component-deployment.yaml
kubectl apply -f k8s/component-service.yaml
kubectl get nodes -o wide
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

Fase 1, LAN host-only. Capturado en
[`docs/evidence/20261208-011249Z-fase1-lan/`](docs/evidence/20261208-011249Z-fase1-lan/).

```
$ kubectl get nodes -o wide
NAME        STATUS   ROLES           AGE   VERSION        INTERNAL-IP     OS-IMAGE             CONTAINER-RUNTIME
machine-a   Ready    control-plane   27m   v1.37.3+k3s1   192.168.56.10   Ubuntu 24.04.5 LTS   containerd://2.3.7-k3s1
machine-b   Ready    <none>          74s   v1.37.3+k3s1   192.168.56.11   Ubuntu 24.04.5 LTS   containerd://2.3.7-k3s1

$ kubectl get pods -o wide
NAME                                    READY   STATUS    RESTARTS   AGE     IP           NODE
component-deployment-6f8df78b6f-b5q9m   1/1     Running   0          2m48s   10.42.0.9    machine-a
component-deployment-6f8df78b6f-l6x65   1/1     Running   0          2m50s   10.42.1.2    machine-b
component-deployment-6f8df78b6f-n74hl   1/1     Running   0          2m48s   10.42.1.3    machine-b
component-deployment-6f8df78b6f-srrwd   1/1     Running   0          2m48s   10.42.0.10   machine-a

$ kubectl get svc component-service -o wide
NAME                TYPE       CLUSTER-IP      PORT(S)        SELECTOR
component-service   NodePort   10.43.202.159   80:30080/TCP   app=reliability-component

$ kubectl get endpointslices -l kubernetes.io/service-name=component-service
NAME                      ADDRESSTYPE   PORTS   ENDPOINTS
component-service-x5q2r   IPv4          8000    10.42.1.3,10.42.1.2,10.42.0.9 + 1 more...
```

**Qué demuestra.** **Replication**: 4 réplicas vivas de un mismo componente.
**Hot Spare**: la `podAntiAffinity` las repartió 2 y 2, de modo que ninguno de los dos nodos
concentra el servicio. **Service Discovery** e **Internal Load Balancing**: un único Service
con ClusterIP estable `10.43.202.159` cuyo EndpointSlice contiene las 4 IPs de pod.

El mismo Service responde por el NodePort de **cualquiera** de los dos nodos, aunque el pod
que atiende esté en el otro — así se ve que el balanceo es interno al clúster y no depende
del nodo por el que se entre:

```
$ curl http://192.168.56.10:30080
{"message":"Hello from the cluster!","host":"component-deployment-6f8df78b6f-b5q9m","node":"machine-a"}

$ curl http://192.168.56.11:30080      # se entra por machine-b...
{"message":"Hello from the cluster!","host":"component-deployment-6f8df78b6f-b5q9m","node":"machine-a"}
                                       # ...y contesta un pod de machine-a
```

### 7.1. Internal Load Balancing — reparto de peticiones

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 40
```

```
=== Reparto por POD (evidencia de Replication + Load Balancing) ===
    12  component-deployment-6f8df78b6f-b5q9m
    10  component-deployment-6f8df78b6f-n74hl
     9  component-deployment-6f8df78b6f-srrwd
     9  component-deployment-6f8df78b6f-l6x65

=== Reparto por NODO (evidencia de Hot Spare entre nodos) ===
    21  machine-a
    19  machine-b

=== Resumen ===
  peticiones OK   : 40/40
  fallidas        : 0
  pods distintos  : 4
  nodos distintos : 2
```

Fichero: [`13-loadtest.txt`](docs/evidence/20261208-011249Z-fase1-lan/13-loadtest.txt).

#### Por qué el tamaño de la muestra es parte de la evidencia

El reparto de kube-proxy en modo iptables es **aleatorio por conexión**, no round-robin (ver
[§8.3](#83-71-y-101-describen-round-robin-donde-hay-selección-aleatoria-error-de-hecho)). Eso
tiene una consecuencia incómoda: con muestras pequeñas el resultado **parece** desequilibrado
aunque el balanceador funcione perfectamente. Se repitió el mismo ensayo sobre el mismo
clúster, cambiando solo el número de peticiones:

| | n = 40 (primera toma) | n = 40 (segunda toma) | n = 200 |
|---|---|---|---|
| reparto por pod | 12 / 10 / 9 / 9 | **16 / 11 / 8 / 5** | 55 / 55 / 46 / 44 |
| reparto por nodo | 21 / 19 | **27 / 13** | 101 / 99 |
| desviación máx. respecto a lo esperado | +20 % | **+60 %** | +10 % |

La segunda toma de 40 peticiones da 16 contra 5 entre dos pods idénticos, sanos y con el mismo
peso. No hay ningún fallo: con `n = 40` y `p = 0,25` la desviación típica es
`√(40 · 0,25 · 0,75) ≈ 2,7`, así que un pod con 16 está a poco más de dos desviaciones de la
media — perfectamente esperable. Al subir a 200 peticiones el reparto converge a
**55 / 55 / 46 / 44**, y por nodo a **101 / 99**.

**Qué demuestra.** Las 4 réplicas reciben tráfico y ninguna está ociosa: el Service reparte
entre todos los miembros del pool. Pero la evidencia honesta del balanceo es la **convergencia
al aumentar la muestra**, no una rotación estricta. Las 10 peticiones que pide el enunciado
§7.1 son demasiado pocas para distinguir "el balanceador funciona" de "el balanceador está
roto": es muy probable que ni siquiera aparezcan los 4 hostnames.

Ficheros: [`12-loadtest.txt`](docs/evidence/20261208-013711Z-fase1-final/12-loadtest.txt) ·
[`13-loadtest-200.txt`](docs/evidence/20261208-013711Z-fase1-final/13-loadtest-200.txt).

### 7.2. Fallo de nodo — Hot Spare

```bash
# Terminal 1 (Windows)
bash scripts/availability-monitor.sh http://192.168.56.10:30080 480
# Terminal 2 (machine-b)
sudo systemctl stop k3s-agent
```

`T0 = 2026-12-08T01:14:15Z` — se detiene el agente de **machine-b**, que en ese momento aloja
2 de las 4 réplicas.

```
=== Resultado ===
  intentos      : 356
  exitosos      : 356
  fallidos      : 0
  disponibilidad: 100.00%
  SIN INTERRUPCION: el servicio respondio durante toda la caida del nodo.
```

Fichero completo:
[`15-availability-defaults.txt`](docs/evidence/20261208-011249Z-fase1-lan/15-availability-defaults.txt).

**Qué demuestra.** Es el experimento central del laboratorio. El enunciado §8.1 se limita a
observar `kubectl get pods -w`, lo que muestra la recuperación pero deja sin responder la
pregunta que de verdad importa: *¿dejó de responder el servicio?* El monitor la responde con
un número: **356 peticiones consecutivas, ninguna perdida, mientras la mitad del clúster
estaba caída**.

#### El detalle que explica por qué no se perdió ni una petición

A los 44 s de la caída, con **machine-b** ya marcado `NotReady`, el estado de los pods y el
estado del balanceador **no coinciden**:

```
$ kubectl get pods -o wide                      # t ≈ 230 s
NAME                                    READY   STATUS    NODE
component-deployment-6f8df78b6f-l6x65   1/1     Running   machine-b      <-- miente
component-deployment-6f8df78b6f-n74hl   1/1     Running   machine-b      <-- miente
component-deployment-6f8df78b6f-qjnm2   1/1     Running   machine-a
component-deployment-6f8df78b6f-srrwd   1/1     Running   machine-a

$ kubectl get endpointslices -l kubernetes.io/service-name=component-service -o jsonpath=...
10.42.1.3   nodo=machine-b   ready=false      <-- ya fuera del pool
10.42.1.2   nodo=machine-b   ready=false      <-- ya fuera del pool
10.42.0.10  nodo=machine-a   ready=true
10.42.0.13  nodo=machine-a   ready=true
```

`kubectl get pods` sigue informando `1/1 Running` para los dos pods de machine-b porque **el
kubelet que debería actualizar ese estado es justamente el que ha desaparecido**: el estado
del pod está congelado en su último valor conocido. El EndpointSlice, en cambio, lo calcula el
*endpoints controller* desde el plano de control, que sí sabe que el nodo no responde, y ya
los ha marcado `ready=false`.

Esa discrepancia es la pieza clave: **kube-proxy enruta según el EndpointSlice, no según
`kubectl get pods`**. Por eso el tráfico dejó de ir a machine-b casi cinco minutos antes de
que sus pods fueran siquiera desalojados. Quien diagnostique mirando solo `kubectl get pods`
—como sugiere el enunciado— concluirá que el servicio está enviando tráfico a pods muertos,
que es exactamente lo contrario de lo que ocurre.

Fichero completo:
[`18-endpoints-durante-fallo.txt`](docs/evidence/20261208-011249Z-fase1-lan/18-endpoints-durante-fallo.txt).

### 7.2 bis. Caída real de la máquina

El experimento anterior sigue el enunciado al pie de la letra. Pero `systemctl stop k3s-agent`
**no apaga los contenedores** (ver [§8.7](#87-systemctl-stop-k3s-agent-no-simula-la-caída-de-una-máquina-error-conceptual)):
simula que el nodo pierde contacto con el plano de control, no que la máquina muere. Para
cerrar esa brecha se repitió el ensayo apagando la VM **en frío**, que sí es una caída real:

```bash
# Terminal 1 (Windows)
bash scripts/availability-monitor.sh http://192.168.56.10:30080 240
# Terminal 2 (Windows)
VBoxManage controlvm machine-b poweroff
```

En ese momento el reparto era **1 pod en machine-a y 3 en machine-b**: la caída se lleva el
75 % de la capacidad de golpe y sin aviso.

```
=== Resultado ===
  intentos      : 162
  exitosos      : 147
  fallidos      : 15
  disponibilidad: 90.74%
  primer fallo  : 01:28:59      <-- el instante exacto del apagado
  ultimo fallo  : 01:31:11
```

```
t(s)     machine-b   endpoints ready=true en el pool
1        Ready       4 de 4          <-- 3 de ellos ya están muertos
50       NotReady    1 de 4
```

**Qué demuestra.** Hubo **48 segundos de servicio degradado** (`01:28:59 → 01:29:47`, 14
fallos consecutivos), y la causa se lee directamente en la segunda tabla: durante 50 s el
EndpointSlice siguió declarando `ready=true` los tres endpoints de una máquina que ya no
existía. kube-proxy repartía entre cuatro destinos de los cuales tres no contestaban, así que
aproximadamente tres de cada cuatro conexiones caían en el vacío hasta agotar el timeout.

El `readinessProbe` **no ayuda aquí**: lo ejecuta el kubelet del propio nodo, y ese kubelet se
apagó con la máquina. Quien detecta la ausencia es el `node-monitor-grace-period` del plano de
control, y tarda sus ~40-50 s. Es decir: el clúster tolera bien la pérdida *anunciada* de un
nodo y mal la pérdida *súbita*, y la diferencia es precisamente la ventana de detección.

El fallo aislado de `01:31:11`, más de dos minutos después, es el otro lado de la misma
moneda: con los valores por defecto los pods no se reprograman hasta los ~348 s, de modo que
**durante casi seis minutos una única réplica absorbió el 100 % del tráfico**. El sistema
respondía, pero al 25 % de su capacidad de diseño y sin ninguna redundancia restante.

| | `systemctl stop` (enunciado) | apagado en frío (real) |
|---|---|---|
| contenedores del nodo | siguen vivos y sirviendo | mueren al instante |
| disponibilidad observada | **100.00 %** (356/356) | **90.74 %** (147/162) |
| ventana degradada | ninguna | 48 s |
| qué mide en realidad | desconexión del plano de control | caída de la máquina |

Ficheros: [`23-availability-crash.txt`](docs/evidence/20261208-011249Z-fase1-lan/23-availability-crash.txt) ·
[`24-timeline-crash.txt`](docs/evidence/20261208-011249Z-fase1-lan/24-timeline-crash.txt).

> **Conclusión para el informe.** La afirmación "el clúster tolera la caída de un nodo sin
> pérdida de servicio" es cierta **solo bajo un modo de fallo concreto**. Enunciada sin
> calificar, es falsa: una caída súbita cuesta aquí ~48 s de servicio degradado. Reducir esa
> ventana es un problema distinto del de restaurar la redundancia, y se ataja con otros
> mandos (`--node-monitor-grace-period`, reintentos en el cliente, `maxUnavailable` en el
> balanceador externo), no con `tolerationSeconds`.

### 7.3. Replication — reconciliación del ReplicaSet

```bash
kubectl delete pod <uno-cualquiera>
kubectl get pods -w
```

```
$ date -u; kubectl delete pod component-deployment-6f8df78b6f-b5q9m
01:13:55 UTC
pod "component-deployment-6f8df78b6f-b5q9m" deleted from default namespace
01:13:58 UTC

$ kubectl get pods -o wide          # 3 segundos despues del borrado
NAME                                    READY   STATUS    RESTARTS   AGE     IP           NODE
component-deployment-6f8df78b6f-l6x65   1/1     Running   0          4m15s   10.42.1.2    machine-b
component-deployment-6f8df78b6f-n74hl   1/1     Running   0          4m13s   10.42.1.3    machine-b
component-deployment-6f8df78b6f-qjnm2   0/1     Running   0          3s      10.42.0.13   machine-a   <-- nueva
component-deployment-6f8df78b6f-srrwd   1/1     Running   0          4m13s   10.42.0.10   machine-a

$ kubectl get replicaset -o wide
NAME                              DESIRED   CURRENT   READY   AGE
component-deployment-6f8df78b6f   4         4         3       4m15s
```

**Qué demuestra.** El borrado es **manual**; la reposición no. El ReplicaSet compara
`DESIRED=4` con `CURRENT` y crea un pod de reemplazo en **3 segundos**, con nombre e IP
nuevos (`qjnm2`, `10.42.0.13`). La columna `READY 3` durante esos instantes es precisamente
el readinessProbe haciendo su trabajo: el pod nuevo ya existe pero **todavía no está en el
pool del balanceador**, así que ninguna petición cae en un proceso que aún no sabe responder.
Ese es el acoplamiento entre **Replication** y **Internal Load Balancing**.

Fichero completo:
[`14-replication-delete-pod.txt`](docs/evidence/20261208-011249Z-fase1-lan/14-replication-delete-pod.txt).

### 7.4. Service Discovery — resolución DNS

```
$ kubectl run dns-probe --image=busybox:1.36 --restart=Never --rm -i       -- nslookup component-service.default.svc.cluster.local

Server:		10.43.0.10
Address:	10.43.0.10:53

Name:	component-service.default.svc.cluster.local
Address: 10.43.202.159
```

**Qué demuestra.** Un pod cualquiera, sin configuración previa y sin conocer ninguna IP,
pregunta por el **nombre lógico** del servicio y CoreDNS (`10.43.0.10`) le devuelve el
ClusterIP `10.43.202.159`. Ese nombre no cambia aunque los pods se borren, se reprogramen o
cambien de nodo — que es exactamente lo que ocurre en §7.2 y §7.3. Eso es **Service
Discovery**: el cliente se acopla a un nombre, no a una instancia.

Fichero completo: [`11-dns.txt`](docs/evidence/20261208-011249Z-fase1-lan/11-dns.txt).

### 7.5. Línea de tiempo de la recuperación

```bash
kubectl get events --sort-by=.lastTimestamp
```

Medida sobre el incidente de §7.2, con los **valores por defecto** de Kubernetes.
`T0 = 01:14:15Z`.

| Instante | Hora real | Evento | Fuente |
|---|---|---|---|
| `t = 0` | `01:14:15Z` | `systemctl stop k3s-agent` en machine-b | manual |
| `t = 47 s` | `01:15:02Z` | `NodeNotReady — Node machine-b status is now: NodeNotReady` | eventos |
| `t = 47 s` | `01:15:02Z` | machine-b recibe los taints `unreachable:NoSchedule` y `unreachable:NoExecute` | `kubectl get node -o jsonpath` |
| `t = 48 s` | `01:15:03Z` | sus 2 pods salen del EndpointSlice (`ready=false`) | `kubectl get endpointslices` |
| `t = 48 s … 348 s` | | **nada**: los pods toleran el taint (`tolerationSeconds: 300`) | — |
| `t = 348 s` | `01:20:03Z` | `TaintManagerEviction — Marking for deletion Pod ...-l6x65` y `...-n74hl` | eventos |
| `t = 348 s` | `01:20:03Z` | `SuccessfulCreate — Created pod: ...-r84hr` y `...-d8rpq` | eventos |
| `t = 350 s` | `01:20:05Z` | los contenedores de reemplazo arrancan en machine-a | eventos |
| **nunca** | | **interrupción del servicio: 0 peticiones perdidas de 356** | monitor de disponibilidad |

**5 minutos y 48 segundos**, no 40. La aritmética es exacta y confirma el diagnóstico de
§8.2: `01:15:03Z + 300 s = 01:20:03Z`. Los 40 s del enunciado son el
`node-monitor-grace-period`, que solo produce el cambio a `NotReady`; el desalojo lo gobierna
un segundo temporizador, `tolerationSeconds`, que el enunciado no menciona.

> Los 47 s —y no 40— son correctos: el `node-monitor-grace-period` cuenta desde el **último
> heartbeat recibido**, no desde que se ejecuta el `stop`. El kubelet renueva su lease cada
> 10 s, así que hasta 10 s del intervalo ya habían transcurrido cuando se detuvo el agente.

Fichero completo: [`19-events.txt`](docs/evidence/20261208-011249Z-fase1-lan/19-events.txt).

#### El tiempo de recuperación es un parámetro, no una constante

Se repitió **el mismo fallo** sobre el mismo clúster, cambiando una sola cosa:

```bash
kubectl patch deployment component-deployment --patch-file k8s/fast-failover-patch.yaml
```

El patch fija `tolerationSeconds: 20` en los taints `not-ready` y `unreachable`, en lugar de
los 300 s que el admission controller `DefaultTolerationSeconds` inyecta automáticamente.
`T0 = 2026-12-08T01:24:32Z`.

```
t(s)     machine-b   estado
2        Ready       4 pods ready · 1 en machine-a, 3 en machine-b
49       NotReady    taints unreachable:NoSchedule + unreachable:NoExecute
69       NotReady    las 4 réplicas ya están en machine-a      <-- desalojo + reprogramación
```

| | por defecto | con el patch |
|---|---|---|
| nodo marcado `NotReady` | 47 s | 49 s |
| réplicas restauradas | **348 s** (5 min 48 s) | **69 s** |
| peticiones perdidas | 0 / 356 | 0 / 112 |
| capacidad perdida al caer el nodo | 50 % (2 de 4 réplicas) | 75 % (3 de 4 réplicas) |

Ficheros: [`21-availability-fast.txt`](docs/evidence/20261208-011249Z-fase1-lan/21-availability-fast.txt) ·
[`22-timeline-fast.txt`](docs/evidence/20261208-011249Z-fase1-lan/22-timeline-fast.txt).

**Lectura arquitectural.** El tiempo de restauración de la redundancia se redujo **5 veces**
sin tocar ni el código, ni la imagen, ni el número de réplicas: solo un parámetro
declarativo. Eso es lo que hace de él una **decisión de diseño** y no una característica del
sistema. El trade-off es el clásico de reliability: 20 s restaura antes la redundancia, pero
hace al clúster más propenso a desalojar pods perfectamente sanos ante una partición de red
transitoria o una pausa de GC en el kubelet — un falso positivo de fallo cuyo coste es un
reinicio innecesario de carga.

Nótese además que en el segundo experimento la caída se llevó **3 de las 4 réplicas** y aun
así no se perdió ninguna petición: la réplica superviviente absorbió el 100 % del tráfico
durante los 69 s. El Hot Spare no exige que sobreviva la mitad del clúster; exige que
sobreviva **al menos una instancia caliente** y que el balanceador se entere a tiempo.


### 7.6. Clúster híbrido con el nodo en la nube

> **Estado: pendiente de ejecución.** Requiere dos cuentas que aún no están creadas: *Azure
> for Students* (crédito de USD 100, sin tarjeta de crédito, incluye 750 h/mes de VM B1s) y
> *Tailscale* (gratis, hasta 100 dispositivos). Todo lo demás ya está listo:
> [`scripts/20-join-tailnet.sh`](scripts/20-join-tailnet.sh) —el **mismo** script para los
> tres nodos— y la imagen `danielxp13/reliability-component:v1` publicada en Docker Hub para
> `linux/amd64` **y** `linux/arm64`, de modo que la arquitectura de la VM de Azure es
> irrelevante.

Una vez creada la VM, la evidencia a capturar es:

```bash
kubectl get nodes -o wide                      # 3 nodos Ready, uno con IP 100.x.x.x
bash scripts/loadtest.sh http://<ip-tailscale-machine-a>:30080 200
bash scripts/collect-evidence.sh fase2-hibrido
```

Lo que debe demostrar: `cloud-azure` aparece en el reparto por nodo del `loadtest` **sin que
se haya tocado ni el Deployment ni el Service**. Ese es el punto del §9 del enunciado — el
clúster no distingue entre un nodo a 2 metros por cable y uno a 8 000 km por WireGuard: para
el scheduler y para kube-proxy son la misma clase de recurso.

```
(pendiente de ejecución)
```

---

## 8. Hallazgos y correcciones al enunciado

Durante la ejecución se detectaron varios puntos en los que seguir el enunciado al pie de la
letra produce un clúster roto o una conclusión incorrecta. Se documentan con la corrección
aplicada; §8.9 recoge además los obstáculos del entorno (Windows + VirtualBox) que el
enunciado no contempla.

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

### 8.7. `systemctl stop k3s-agent` no simula la caída de una máquina *(error conceptual)*

El enunciado §8.1 propone detener el agente para "simular el fallo del nodo". La unidad de
systemd que instala k3s lleva:

```
$ grep -E "KillMode|Delegate" /etc/systemd/system/k3s-agent.service
KillMode=process
Delegate=yes
```

`KillMode=process` significa que systemd mata **únicamente el proceso principal** y deja vivos
a sus hijos — entre ellos `containerd` y **todos los contenedores del nodo**. Es deliberado:
permite reiniciar o actualizar el agente sin tumbar la carga de trabajo.

Consecuencia: `systemctl stop k3s-agent` simula una **desconexión del plano de control**, no la
caída de la máquina. Los pods siguen escuchando y respondiendo durante los ~45 s que tarda el
plano de control en sacarlos del EndpointSlice. Se observa directamente en el registro del
monitor: 33 s *después* del `stop`, peticiones seguían siendo atendidas por pods de machine-b.

Son dos modos de fallo con consecuencias muy distintas, y conviene no presentar uno como el
otro. Por eso se ejecutó también la caída real ([§7.2 bis](#72-bis-caída-real-de-la-máquina)),
apagando la VM en frío con `VBoxManage controlvm machine-b poweroff`.

### 8.8. La anti-afinidad `preferred` no reequilibra tras un rolling update *(observado)*

El reparto inicial fue el esperado: 2 pods por nodo. Pero después de cada `kubectl patch` del
Deployment —que dispara un rolling update— la distribución quedó sesgada: **1 / 3** en una
ocasión y **3 / 1** en otra.

La causa es que `preferredDuringSchedulingIgnoredDuringExecution` se evalúa **en el momento de
programar cada pod, de uno en uno**. Durante un rolling update, mientras los pods viejos
todavía ocupan el nodo A, el scheduler prefiere el nodo B para los nuevos; cuando los viejos
mueren, nada vuelve a mirar el reparto. El sufijo `IgnoredDuringExecution` del nombre lo dice
literalmente: la regla **no se reevalúa una vez el pod está corriendo**.

No es un fallo —y de hecho la caída con reparto 3/1 demostró que el Hot Spare aguanta perder
el 75 % de la capacidad—, pero sí desmiente la lectura intuitiva de que la anti-afinidad
"mantiene" las réplicas repartidas.

**Corrección, verificada:** [`k8s/spread-constraint-patch.yaml`](k8s/spread-constraint-patch.yaml)
añade un `topologySpreadConstraints` con `maxSkew: 1` y `whenUnsatisfiable: DoNotSchedule`.
A diferencia de la anti-afinidad, el scheduler lo evalúa contra el **conjunto completo** de
pods del selector, de modo que la diferencia entre el nodo más y el menos cargado no puede
pasar de 1. Aplicado sobre el reparto sesgado:

```
=== Antes: reparto sesgado tras el rolling update (anti-afinidad 'preferred') ===
      1 machine-a
      3 machine-b

$ kubectl patch deployment component-deployment --patch-file k8s/spread-constraint-patch.yaml

=== Despues: topologySpreadConstraints maxSkew=1 / DoNotSchedule ===
      2 machine-a
      2 machine-b
```

El precio de `DoNotSchedule` es que es un **requisito duro**: si solo quedara un nodo
disponible, algunas réplicas se quedarían `Pending` en vez de amontonarse. Es la decisión
correcta para el objetivo del Hot Spare —que ningún nodo concentre el servicio— pero es una
decisión, no un ajuste neutro.

Fichero: [`25-topology-spread.txt`](docs/evidence/20261208-011249Z-fase1-lan/25-topology-spread.txt).

### 8.9. Trampas del entorno encontradas al ejecutar *(fuera del enunciado)*

El enunciado da por hecho dos máquinas Ubuntu ya instaladas y accesibles. Montarlas desde
Windows 11 + VirtualBox 7.2 reveló cuatro obstáculos que costaron tiempo real y cuya
corrección está incorporada a los scripts:

| Síntoma | Causa | Corrección |
|---|---|---|
| La VM recién instalada acepta la conexión TCP en el puerto reenviado, pero la corta de inmediato (`Error reading SSH protocol banner`) | La plantilla de autoinstall de VirtualBox **no instala `openssh-server`**; el instalador gráfico sí lo ofrece como casilla. `dpkg -l \| grep -c openssh-server` devolvía `0` | `--post-install-command="apt-get install -y openssh-server"` en [`00-create-vms.ps1`](scripts/00-create-vms.ps1) |
| Durante la instalación, el puerto 2222 ya responde con un banner SSH válido | El **instalador en vivo** de Ubuntu ejecuta su propio `sshd`. Confundirlo con el sistema instalado lleva a configurar la máquina equivocada | La señal fiable es el **cambio de clave de host**; el script de bootstrap además aborta si la raíz es `squashfs`/`overlay` |
| `VBoxManage clonevm ... --mac-address-policy AllGenerateNew` falla con `Unknown option` | VirtualBox 7.2 retiró esa opción de `clonevm` (sigue existiendo en `import`). El valor por defecto ya es regenerar todas las MAC; conservarlas exige `--options=keepallmacs` | se eliminó el flag |
| `kubectl --kubeconfig "D:\lab 8\.kube\config" get nodes` falla con `error: open C:\Users\<usuario>\.kube\config: The system cannot find the path specified` | El `kubectl.exe` que distribuye **Docker Desktop** abre la ruta por defecto *antes* de procesar `--kubeconfig` o `$env:KUBECONFIG`, y aborta si ese directorio no existe, aunque el kubeconfig indicado sea válido | [`get-kubeconfig.ps1`](scripts/get-kubeconfig.ps1) crea `%USERPROFILE%\.kube\` vacío |

Las dos primeras tienen el mismo trasfondo y merecen subrayarse: **un canal que responde no
es un canal que sirva**. Es la misma distinción que el laboratorio enseña con el
`readinessProbe` (un pod `Running` no es un pod listo) aplicada al entorno de provisión.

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
│   ├── fast-failover-patch.yaml       experimento sobre tolerationSeconds (§8.2)
│   └── spread-constraint-patch.yaml   reparto estricto entre nodos (§8.8)
├── scripts/
│   ├── 00-create-vms.ps1              crea las VMs en VirtualBox
│   ├── 10-install-server.sh           §5.2 — control plane
│   ├── 11-install-agent.sh            §5.3 — worker
│   ├── 12-prepare-clone.sh            corrige el clon (hostname, machine-id)
│   ├── 13-configure-network.sh        IP estatica de la LAN host-only
│   ├── 20-join-tailnet.sh             §9 — el MISMO script en los 3 nodos
│   ├── build-and-push.ps1             opcion A: imagen multi-arch a Docker Hub
│   ├── export-image.ps1               opcion B: exporta a .tar, sin registro
│   ├── import-image.sh                opcion B: importa en containerd de k3s
│   ├── _docker-common.ps1             helpers de Docker compartidos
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
