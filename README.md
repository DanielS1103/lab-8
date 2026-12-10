# Laboratorio 8 — Reliability

**Software Architecture · 2026-II · Universidad Nacional de Colombia**
Docente: Jeisson Andrés Vergara Vargas

## Integrantes

**Daniel Acosta**

---

Este documento presenta el laboratorio como **evidencia gráfica**: las vistas
arquitecturales del sistema y, después, los **18 pasos** ejecutados, cada uno con su
comando, su captura de pantalla y una lectura breve de lo que demuestra.

El desarrollo argumentado de cada hallazgo —y la discusión completa de las
correcciones al enunciado— está en el informe técnico extendido:
[`docs/informe-tecnico.md`](docs/informe-tecnico.md). Las salidas en bruto de todos los
experimentos están en [`docs/evidence/`](docs/evidence/).

---

## 1. El patrón Cluster en una página

Un **clúster** es un conjunto de nodos que cooperan para prestar un servicio con mayor
disponibilidad que la alcanzable por un nodo aislado. No es un mecanismo único, sino la
**composición de cuatro sub-patrones**: réplicas sin descubrimiento no se encuentran;
descubrimiento sin balanceo usa una sola; balanceo sin réplicas calientes reparte hacia
cosas que aún arrancan; y los tres sin reconciliación se degradan solos hasta el punto
único de fallo del principio.

Esta tabla es el índice del laboratorio: ancla cada sub-patrón a su mecanismo, al archivo
que lo declara y al paso que lo demuestra.

| Sub-patrón | Mecanismo en Kubernetes | Dónde se declara | Paso |
|---|---|---|---|
| **Replication** | `spec.replicas: 4`; el **ReplicaSet** reconcilia el estado deseado contra el real, de forma continua | [`k8s/component-deployment.yaml`](k8s/component-deployment.yaml) | [8](#paso-8--replication-el-replicaset-reconcilia-solo) |
| **Hot Spare** | Las 4 réplicas están vivas y sirviendo: no hay primario ni standby, luego no hay arranque en frío. `podAntiAffinity` las reparte entre nodos distintos | [`k8s/component-deployment.yaml`](k8s/component-deployment.yaml) | [10](#paso-10--el-instante-en-que-el-balanceador-y-kubectl-se-contradicen), [11](#paso-11--disponibilidad-durante-la-desconexión-del-nodo), [12](#paso-12--disponibilidad-durante-la-caída-real-de-la-máquina) |
| **Service Discovery** | Objeto **Service**: IP virtual estable (ClusterIP) y nombre registrado en el DNS interno (CoreDNS) | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [6](#paso-6--service-discovery-el-nombre-lógico-resuelve-a-la-clusterip) |
| **Internal Load Balancing** | **kube-proxy** programa reglas iptables en cada nodo para repartir entre los pods del selector | [`k8s/component-service.yaml`](k8s/component-service.yaml) | [7](#paso-7--internal-load-balancing-reparto-de-200-peticiones), [9](#paso-9--el-pool-real-sobre-el-que-se-reparte) |

Los dos primeros se configuran en el **Deployment**; los dos últimos en el **Service**. Esa
frontera no es arbitraria: el Deployment responde *cuántas copias y dónde*, el Service
responde *cómo se las alcanza*.

Los cuatro se ejercitaron además sobre una topología **híbrida y heterogénea** —dos nodos
locales x86-64 y uno remoto ARM64 unido por VPN— **sin cambiar una sola línea de los dos
manifiestos** ([paso 18](#paso-18--el-clúster-híbrido-balanceando)). Que los mismos cuatro
mecanismos sigan funcionando sin saber nada de la ubicación ni de la arquitectura de los
nodos es la propiedad que el patrón promete.

---

## 2. Vistas arquitecturales

### 2.1. Vista de Descomposición

*Desglosa el patrón hasta tocar fondo: de la abstracción arquitectural al mecanismo
concreto de Kubernetes, y de ahí al paso de este informe que lo mide.*

![Vista de Descomposición: los cuatro sub-patrones del patrón Cluster desglosados en sus mecanismos de Kubernetes y en la evidencia que los demuestra](docs/diagrams/04-vista-descomposicion.svg)

Conviene fijarse en que **el nivel 3 no contiene ningún componente escrito para este
laboratorio**: son todos mecanismos que Kubernetes ya trae. El trabajo arquitectural no
consistió en construir el patrón sino en configurarlo y demostrar que cumple lo que promete.
El único código propio es el componente replicado, que no sabe nada de todo esto.

### 2.2. Vista de Despliegue

*Evidencia **Replication** y **Hot Spare**: dónde está materialmente cada réplica y por qué
la pérdida de una máquina no puede llevárselas todas.*

![Vista de Despliegue: los tres nodos del clúster, la red de pods sobre la VPN y los componentes desplegados en cada uno](docs/diagrams/01-vista-despliegue.svg)

### 2.3. Vista de Componentes y Conectores

*Evidencia **Service Discovery** e **Internal Load Balancing**: quién habla con quién, por
qué protocolo y por qué puerto. Las cajas discontinuas agrupan los componentes de cada
sub-patrón.*

![Vista de Componentes y Conectores: los componentes del clúster agrupados por sub-patrón, con sus conectores etiquetados](docs/diagrams/02-vista-componentes.svg)

### 2.4. Vista de Capas

*Responde la pregunta siguiente a la anterior: no quién habla con quién, sino quién tiene
**permitido** hacerlo. En rojo, el único salto de capa real del sistema.*

![Vista de Capas: los seis niveles del clúster y las relaciones allowed-to-use entre ellos](docs/diagrams/03-vista-capas.svg)

### 2.5. Vista de Secuencia — recuperación ante fallo de nodo

*Evidencia la **interacción** de los cuatro sub-patrones en el tiempo. Los tiempos son los
medidos en el laboratorio con la configuración por defecto.*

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
    Note over C,MA: El servicio sigue respondiendo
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

**Lectura.** El diagrama separa dos cosas que el enunciado mezcla:

- **Continuidad del servicio** (bloque verde): es *inmediata*, y es mérito del **Hot Spare**
  más el **Internal Load Balancing**. No depende de ningún temporizador, porque las réplicas
  supervivientes ya estaban calientes.
- **Restauración de la redundancia** (de `t=47s` en adelante): es *lenta y configurable*, y
  es mérito de la **Replication**. Devuelve el sistema a 4 réplicas para poder sobrevivir al
  *siguiente* fallo.

---

## 3. Montaje del clúster

### Paso 1 — La imagen del componente, multi-arquitectura

```powershell
docker buildx imagetools inspect danielxp13/reliability-component:v1
```

![Paso 1 — el manifiesto de la imagen publicada en Docker Hub declara dos plataformas: linux/amd64 y linux/arm64](docs/screenshots/01-imagen-multiarch.jpeg)

**Lectura.** Dos entradas en `Manifests`, con `Platform: linux/amd64` y `linux/arm64`.

**Qué demuestra.** Decisión tomada antes de que se notara: es lo que permitirá, en el
[paso 17](#paso-17--la-red-de-pods-atraviesa-la-vpn-de-extremo-a-extremo), que un nodo ARM
de Azure ejecute el mismo Deployment sin modificarlo.

### Paso 2 — Las máquinas virtuales

![Paso 2 — el Administrador de VirtualBox con machine-a y machine-b en ejecución](docs/screenshots/02-virtualbox-vms.png)

**Lectura.** `machine-a` y `machine-b`, ambas «Corriendo», Ubuntu 24.04 LTS, 2560 MB de RAM
y 2 procesadores cada una.

**Qué demuestra.** El sustrato físico del clúster. `machine-b` se creó clonando
`machine-a`, lo que obligó a corregir el `machine-id` duplicado que arrastra el clon
(hallazgo 5 de la [tabla final](#8-hallazgos)).

### Paso 3 — La configuración del plano de control

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.10 "systemctl cat k3s | grep -A 18 '^ExecStart=/usr/local/bin/k3s'"
```

![Paso 3 — los flags con los que arranca k3s server en machine-a, grabados en la unidad de systemd](docs/screenshots/03-k3s-server-flags.png)

**Lectura.** `--node-ip 192.168.56.10`, `--advertise-address 100.120.100.88`, **dos**
`--tls-san` (la IP de LAN y la del tailnet) y `--flannel-iface tailscale0`.

**Qué demuestra.** Toda la decisión de diseño de la Fase 2 en una pantalla. k3s no se
configura con YAML sino con estos flags, y gobiernan **dos planos independientes**: el
`--node-ip` mantiene el plano de control en la LAN —por eso el kubeconfig de Windows nunca
se rompió— mientras `--flannel-iface` muda el plano de datos al túnel VPN.

### Paso 4 — La configuración del nodo trabajador

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.11 "systemctl cat k3s-agent | grep -A 14 '^ExecStart=/usr/local/bin/k3s' | sed 's/K10[A-Za-z0-9:]*/<token-redactado>/'"
```

![Paso 4 — los flags del agente en machine-b, con el token de unión al clúster tachado](docs/screenshots/04-k3s-agent-flags.png)

**Lectura.** `--server https://192.168.56.10:6443`, el token tachado, `--node-ip
192.168.56.11` y el mismo `--flannel-iface tailscale0`.

**Qué demuestra.** Un agente es un nodo con dos datos más: a quién obedece y con qué
credencial. El `sed` del comando no es cosmético: la unidad guarda el token en texto plano,
y es la credencial con la que cualquiera puede unir un nodo al clúster.

### Paso 5 — El clúster completo

```powershell
kubectl get nodes -o wide
kubectl get pods -o wide
kubectl get svc component-service
```

![Paso 5 — tres nodos Ready, cuatro pods repartidos entre ellos y el Service con su ClusterIP estable](docs/screenshots/05-cluster-completo.jpeg)

**Lectura.** Tres nodos `Ready`; en `KERNEL-VERSION`, `cloud-azure` corre **arm64** frente al
**amd64** de los otros dos. Cuatro pods `1/1 Running` repartidos 2 / 1 / 1. Un Service
`NodePort` con ClusterIP `10.43.202.159` y `80:30080/TCP`.

**Qué demuestra.** El patrón Cluster entero, operativo, en una sola captura: cuatro réplicas
(Replication), repartidas entre máquinas distintas (Hot Spare), tras una dirección única
(Service Discovery) que reparte el tráfico (Load Balancing). Y la heterogeneidad del
clúster, visible en la columna de arquitectura.

---

## 4. Los cuatro sub-patrones, demostrados

### Paso 6 — Service Discovery: el nombre lógico resuelve a la ClusterIP

```powershell
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl exec $p -- python -c "import socket; n='component-service.default.svc.cluster.local'; print(n, '->', socket.gethostbyname(n))"
```

![Paso 6 — desde dentro de un pod, el FQDN del Service resuelve a la ClusterIP 10.43.202.159](docs/screenshots/06-service-discovery.png)

**Lectura.** `component-service.default.svc.cluster.local -> 10.43.202.159`.

**Qué demuestra.** La consulta sale **desde dentro de un pod**, que es donde el Service
Discovery tiene sentido. Las IPs de los pods cambian cada vez que uno muere o se
reprograma; la ClusterIP no cambia nunca, y CoreDNS es quien traduce el nombre estable a
ella. Ningún cliente necesita conocer una sola IP de pod.

### Paso 7 — Internal Load Balancing: reparto de 200 peticiones

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 200
```

![Paso 7 — el reparto de 200 peticiones entre los cuatro pods y los tres nodos del clúster](docs/screenshots/07-loadbalancing.png)

**Lectura.** `200/200` peticiones correctas, **4 pods distintos**, **3 nodos distintos**.
Reparto por pod: 57 / 55 / 47 / 41. Por nodo: `machine-a` 102, `cloud-azure` 57,
`machine-b` 41.

**Qué demuestra.** El reparto no es perfectamente uniforme, y **así debe ser**: kube-proxy
en modo iptables usa reglas `statistic mode random probability`, es decir selección
*aleatoria* independiente por conexión, no round-robin. El enunciado describe round-robin y
manda probar con 10 peticiones; con 10 sobre 4 pods es muy probable no ver los cuatro y
concluir erróneamente que el balanceador falla. La evidencia honesta es un conteo sobre
varias decenas, que tiende al reparto uniforme sin alcanzarlo (hallazgo 3).

### Paso 8 — Replication: el ReplicaSet reconcilia solo

```powershell
# ventana 1
kubectl get pods -w
# ventana 2
kubectl delete pod ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
```

![Paso 8 — al borrar un pod a mano, el ReplicaSet crea su reemplazo: Terminating, Pending, ContainerCreating, Running](docs/screenshots/08-replication.png)

**Lectura.** El pod `9ffl8` pasa a `Terminating`; sin que nadie lo pida aparece `ms4ph`, que
recorre `Pending → ContainerCreating → Running` en unos 25 segundos. El clúster vuelve a
cuatro réplicas.

**Qué demuestra.** Replication **no es tener copias**, es tener un controlador que vigila su
número sin parar. Nadie ordenó crear ese pod: el ReplicaSet observó que el estado real (3)
difería del declarado (4) y cerró la diferencia. Es la propiedad que impide que el clúster
se degrade solo hasta el punto único de fallo del principio.

### Paso 9 — El pool real sobre el que se reparte

```powershell
kubectl get endpointslices -l kubernetes.io/service-name=component-service -o "jsonpath={range .items[*].endpoints[*]}{.addresses[0]}{'  nodo='}{.nodeName}{'  ready='}{.conditions.ready}{'\n'}{end}"
```

![Paso 9 — el EndpointSlice del Service lista las cuatro IPs de pod, todas con ready=true](docs/screenshots/09-endpointslice.png)

**Lectura.** Cuatro endpoints, uno por pod, todos `ready=true`, con el nodo de cada uno.

**Qué demuestra.** Este objeto es el pool de destinos que kube-proxy sortea, y **no es una
lista que nadie escribiera**: el clúster la mantiene a partir del `selector` del Service. Un
pod nace y entra solo; muere y sale solo. Guardar esta captura importa porque el
[paso 10](#paso-10--el-instante-en-que-el-balanceador-y-kubectl-se-contradicen) muestra el
mismo objeto durante un fallo, y la diferencia es el hallazgo central del laboratorio.

---

## 5. Fallo de nodo

Experimento con el monitor de disponibilidad corriendo en una ventana y el fallo provocado
en otra. Es el ensayo que de verdad mide fiabilidad, porque responde a la única pregunta que
importa: **¿dejó de responder el servicio?**

![El monitor de disponibilidad en marcha, registrando una petición por segundo con el pod y el nodo que la atendió](docs/screenshots/10a-monitor-en-marcha.png)

### Paso 10 — El instante en que el balanceador y `kubectl` se contradicen

```powershell
kubectl get nodes
kubectl get pods -o wide
kubectl get endpointslices -l kubernetes.io/service-name=component-service -o "jsonpath={range .items[*].endpoints[*]}{.addresses[0]}{'  nodo='}{.nodeName}{'  ready='}{.conditions.ready}{'\n'}{end}"
```

![Paso 10 — machine-b figura NotReady, sus pods siguen apareciendo Running, y el EndpointSlice ya los tiene en ready=false](docs/screenshots/10-nodo-notready.jpeg)

**Lectura.** Tres salidas que no concuerdan: `machine-b` está `NotReady`; sus dos pods
(`kjgv5` y `ms4ph`) siguen informando `1/1 Running`; y en el EndpointSlice esas mismas dos
direcciones —`10.42.1.29` y `10.42.1.32`— ya figuran **`ready=false`**, mientras las de
`machine-a` y `cloud-azure` siguen en `ready=true`.

**Qué demuestra.** Es la captura más reveladora del laboratorio. `kubectl get pods` informa
`Running` porque **el kubelet que debería actualizar ese estado es justamente el que
desapareció**: el dato está congelado en su último valor conocido. El EndpointSlice, en
cambio, lo calcula el plano de control, que sí sabe que el nodo no responde.

Y lo que decide el tráfico es el segundo, no el primero: **kube-proxy enruta según el
EndpointSlice**. Por eso el servicio dejó de usar `machine-b` casi cinco minutos antes de
que sus pods fueran siquiera desalojados. Quien diagnostique mirando solo `kubectl get pods`
—como propone el enunciado— concluirá que el clúster está enviando tráfico a pods muertos,
que es exactamente lo contrario de lo que ocurre.

### Paso 11 — Disponibilidad durante la desconexión del nodo

```bash
# ventana 1
bash scripts/availability-monitor.sh http://192.168.56.10:30080 480
# ventana 2
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.11 "sudo systemctl stop k3s-agent"
```

![Paso 11 — resultado del monitor: 335 de 336 peticiones correctas durante la caída del nodo, 99.70 % de disponibilidad](docs/screenshots/11-disponibilidad-stop.png)

**Lectura.** 336 intentos, 335 exitosos, **1 fallido**, **99.70 %** de disponibilidad. El
primer y el último fallo son el mismo instante: `03:24:48`.

**Qué demuestra.** El servicio siguió respondiendo mientras un nodo entero estaba caído, con
un único hueco de un segundo. Que primer y último fallo coincidan dice que **no hubo ventana
degradada**: fue un fallo puntual, en el instante en que el plano de control reclasificó los
endpoints, no un periodo de indisponibilidad.

Conviene señalar que la ejecución de la Fase 1 dio **356/356, 100 %**
([`15-availability-defaults.txt`](docs/evidence/20261208-011249Z-fase1-lan/15-availability-defaults.txt)).
La diferencia entre 100 % y 99.70 % es un fallo aislado, y lo honesto es reportar ambos: la
continuidad del servicio bajo este modo de fallo es muy alta, pero **no es exactamente
perfecta**, y afirmarlo sin matiz sería ir más allá de lo medido.

### Paso 12 — Disponibilidad durante la caída real de la máquina

```bash
# ventana 1
bash scripts/availability-monitor.sh http://192.168.56.10:30080 240
# ventana 2
VBoxManage controlvm machine-b poweroff
```

![Paso 12 — con la máquina apagada en frío la disponibilidad cae al 95.42 %, con una ventana degradada de 48 segundos](docs/screenshots/12-disponibilidad-crash.png)

**Lectura.** 153 intentos, 146 exitosos, **7 fallidos**, **95.42 %**. Primer fallo
`03:33:17`, último `03:34:05`: una ventana degradada de **48 segundos**.

**Qué demuestra.** Es el contraste con el paso anterior, y es un hallazgo: **los dos
experimentos miden cosas distintas**.

| | `systemctl stop` (paso 11) | apagado en frío (paso 12) |
|---|---|---|
| contenedores del nodo | siguen vivos y sirviendo | mueren al instante |
| disponibilidad observada | **99.70 %** (335/336) | **95.42 %** (146/153) |
| ventana degradada | ninguna (1 fallo aislado) | **48 s** |
| qué mide en realidad | desconexión del plano de control | caída de la máquina |

`systemctl stop k3s-agent` **no apaga los contenedores**: simula que el nodo pierde contacto
con el plano de control, no que la máquina muere. En la caída real nadie puede avisar, y el
`readinessProbe` no ayuda —lo ejecuta el kubelet del propio nodo, que se apagó con él—. Quien
detecta la ausencia es el `node-monitor-grace-period` del plano de control, y tarda sus
~48 s. Esa ventana se midió idéntica en la Fase 1
([`23-availability-crash.txt`](docs/evidence/20261208-011249Z-fase1-lan/23-availability-crash.txt)),
y que se reproduzca la convierte en medición y no en anécdota.

> **Conclusión.** «El clúster tolera la caída de un nodo sin pérdida de servicio» es cierto
> **solo bajo un modo de fallo concreto**. Enunciado sin calificar, es falso: una caída
> súbita cuesta aquí ~48 s de servicio degradado.

---

## 6. El tiempo de recuperación es un parámetro de diseño

### Paso 13 — El temporizador que el enunciado no menciona

```powershell
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl get pod $p -o "jsonpath={range .spec.tolerations[*]}{.key}{'  -> '}{.tolerationSeconds}{'s'}{'\n'}{end}"
```

![Paso 13 — las tolerancias por defecto de un pod: 300 segundos para not-ready y para unreachable](docs/screenshots/13-tolerancia-default.png)

**Lectura.** `node.kubernetes.io/not-ready -> 300s` y `node.kubernetes.io/unreachable ->
300s`.

**Qué demuestra.** El enunciado afirma que al caer un nodo los pods se reprograman «en
aproximadamente 40 segundos». Son **dos temporizadores independientes**, y el enunciado
nombra solo el primero:

```
t=0      el nodo muere
t≈40-48s node-monitor-grace-period  → NotReady + taint     ← los 40 s del enunciado
t≈348s   tolerationSeconds (300)    → los pods se desalojan y reprograman
```

Y el dato revelador es que **estas tolerancias no están en el YAML**: nadie las escribió. Las
inyecta en cada pod el admission controller `DefaultTolerationSeconds`. Por eso preguntarle
al Deployment devuelve vacío y hay que preguntarle al pod.

### Paso 14 — Y se puede cambiar

```powershell
kubectl patch deployment component-deployment --patch-file k8s/fast-failover-patch.yaml
Start-Sleep -Seconds 25
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl get pod $p -o "jsonpath={range .spec.tolerations[*]}{.key}{'  -> '}{.tolerationSeconds}{'s'}{'\n'}{end}"
```

![Paso 14 — tras aplicar el patch, las mismas tolerancias bajan de 300 a 20 segundos](docs/screenshots/14-tolerancia-parcheada.png)

**Lectura.** `deployment.apps/component-deployment patched`, y los pods nuevos muestran
`-> 20s` en las dos tolerancias.

**Qué demuestra.** El tiempo de recuperación **es un mando de diseño, no una constante del
sistema**. El patch ([`k8s/fast-failover-patch.yaml`](k8s/fast-failover-patch.yaml)) cambia
un solo parámetro y reduce la reprogramación de ~348 s a ~68 s. El trade-off es el clásico
de fiabilidad: bajarlo acelera la recuperación pero aumenta el riesgo de desalojar pods sanos
ante una partición de red transitoria, es decir, ante un falso positivo de fallo.

---

## 7. Extensión a la nube por VPN

### Paso 15 — El nodo remoto

```powershell
az vm list -g lab8-reliability -d -o table
```

![Paso 15 — la máquina virtual cloud-azure, en ejecución en la región northcentralus](docs/screenshots/15-azure-vm.png)

**Lectura.** `cloud-azure`, tamaño `Standard_B2pts_v2`, `VM running`, IP pública
`65.52.233.11`, región `northcentralus`.

**Qué demuestra.** `B2pts_v2` es **ARM64**. El tamaño que pide el enunciado (`B1s`) no se
ofrece a las suscripciones Azure for Students en las regiones disponibles, y de esa
restricción del proveedor salió la necesidad de la imagen multi-arquitectura del
[paso 1](#paso-1--la-imagen-del-componente-multi-arquitectura) (hallazgo 10).

### Paso 16 — Los tres nodos en la VPN

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.10 "tailscale status"
```

![Paso 16 — los tres nodos del clúster con sus direcciones del tailnet y la conexión directa hacia el nodo de Azure](docs/screenshots/16-tailnet.png)

**Lectura.** `machine-a` 100.120.100.88, `cloud-azure` 100.113.21.69, `machine-b`
100.103.95.51. Hacia Azure: `active; direct 65.52.233.11:41641`.

**Qué demuestra.** `direct` significa que WireGuard estableció conexión punto a punto sin
pasar por un relay. Las tres máquinas se ven ahora como si estuvieran en la misma LAN, y es
*dentro* de ese túnel por donde viajará la red de pods del clúster.

*(La columna de la cuenta aparece tachada en la captura: el comando se ejecutó con un `sed`
que la sustituye, para no publicar el identificador del tailnet.)*

### Paso 17 — La red de pods atraviesa la VPN de extremo a extremo

```bash
bash scripts/32-verify-pod-network.sh
```

![Paso 17 — conectividad verificada entre los pods de los tres nodos y transferencia de 1 MB entre cada par](docs/screenshots/17-red-de-pods.png)

**Lectura.** Las 6 combinaciones de ping entre pods de nodos distintos dan `OK`. Las 6
transferencias TCP de **1 048 576 bytes** dan `OK`. Veredicto: «RED DE PODS CORRECTA entre
todos los nodos, incluidos los paquetes grandes».

**Qué demuestra.** Es la única prueba que distingue un clúster **sano** de uno meramente
`Ready`. El fallo por MTU es silencioso y parcial: `tailscale0` tiene MTU 1280 y flannel
resta 50 por la encapsulación VXLAN, así que la MTU efectiva debe quedar en **1230**; si
flannel no la ajusta, los nodos salen `Ready`, las respuestas JSON cortas pasan, el health
check pasa, **y cualquier transferencia grande se cuelga**. Un `ping` no lo detecta: por eso
el script transfiere 1 MB. La comprobación de MTU en los tres nodos está en
[`20-red-de-pods.txt`](docs/evidence/20261208-182114Z-fase2-hibrido/20-red-de-pods.txt)
(hallazgos 1 y 11).

### Paso 18 — El clúster híbrido balanceando

```powershell
kubectl get deployment component-deployment -o jsonpath='{.metadata.creationTimestamp}'
```

![Paso 18a — el Deployment conserva su fecha de creación original, anterior a la migración a la nube](docs/screenshots/18a-deployment-original.png)

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 200
```

![Paso 18 — 200 peticiones repartidas entre los tres nodos, incluido el nodo remoto en Azure](docs/screenshots/18-hibrido-balanceando.jpeg)

**Lectura.** `creationTimestamp: 2026-12-08T01:09:43Z`. Y en el load test, `200/200`
peticiones, 4 pods, **3 nodos**: `machine-b` 98, `cloud-azure` 58, `machine-a` 44.

**Qué demuestra.** Dos cosas a la vez, y es el cierre del laboratorio.

La **fecha es anterior a la migración**, lo que prueba que es el Deployment original de la
Fase 1, nunca reaplicado. Importa porque el §9.2 del enunciado manda desinstalar k3s en los
tres nodos para extender el clúster —lo que borraría el datastore y con él el Deployment—
mientras su §9.4 pide demostrar que el Deployment sobrevive. Son instrucciones
contradictorias; la migración en caliente resuelve la contradicción en vez de elegir un lado
(hallazgo 4).

Y el **reparto incluye `cloud-azure`** sin que se tocara una sola línea de los dos
manifiestos. El clúster no distingue un nodo a dos metros por cable de otro a miles de
kilómetros por WireGuard: eso es, exactamente, lo que el patrón Cluster promete.

> **El límite del patrón.** Ese nodo remoto responde a **~122 ms de media** frente a los
> **~1.1 ms** de la LAN local: unas **115 veces más lejos**
> ([`27-latencia.txt`](docs/evidence/20261208-182114Z-fase2-hibrido/27-latencia.txt)). Y aun
> así recibe una de cada tres peticiones: kube-proxy sortea con probabilidad uniforme y **es
> ciego a la latencia**. El patrón Cluster da disponibilidad; no da rendimiento, y nada en él
> mira la distancia.

---

## 8. Hallazgos

Once hallazgos surgidos de ejecutar el laboratorio. El desarrollo argumentado de cada uno,
con su evidencia completa, está en [`docs/informe-tecnico.md`](docs/informe-tecnico.md), §8.

| # | Hallazgo | Tipo | Dónde se ve |
|---|---|---|---|
| 1 | El §9.2 omite `--flannel-iface=tailscale0`: sin él los pods de nodos distintos no se ven y el clúster híbrido no funciona | bloqueante | pasos [3](#paso-3--la-configuración-del-plano-de-control), [17](#paso-17--la-red-de-pods-atraviesa-la-vpn-de-extremo-a-extremo) |
| 2 | El §8.1 afirma una recuperación en ~40 s que no ocurre: confunde `node-monitor-grace-period` (40 s) con `tolerationSeconds` (300 s) | error de hecho | pasos [13](#paso-13--el-temporizador-que-el-enunciado-no-menciona), [14](#paso-14--y-se-puede-cambiar) |
| 3 | El §7.1 describe round-robin donde kube-proxy hace selección **aleatoria**; con 10 peticiones el experimento del enunciado parece fallar sin fallar | error de hecho | paso [7](#paso-7--internal-load-balancing-reparto-de-200-peticiones) |
| 4 | El §9.2 manda desinstalar k3s y el §9.4 pide demostrar que el Deployment sobrevive: instrucciones contradictorias | inconsistencia interna | paso [18](#paso-18--el-clúster-híbrido-balanceando) |
| 5 | Clonar una VM duplica el `machine-id`, y k3s lo usa para identificar nodos: dos nodos se pisan entre sí | trampa de implementación | paso [2](#paso-2--las-máquinas-virtuales) |
| 6 | Mejoras al manifiesto del enunciado: `readinessProbe`, `resources.requests` y `NODE_NAME` por downward API, sin las cuales la evidencia no se puede construir | mejora aplicada | pasos [5](#paso-5--el-clúster-completo), [9](#paso-9--el-pool-real-sobre-el-que-se-reparte) |
| 7 | `systemctl stop k3s-agent` no simula la caída de una máquina: deja los contenedores vivos, y mide la desconexión del plano de control | error conceptual | pasos [11](#paso-11--disponibilidad-durante-la-desconexión-del-nodo), [12](#paso-12--disponibilidad-durante-la-caída-real-de-la-máquina) |
| 8 | Ninguna regla de reparto reequilibra pods **ya en marcha**: `maxSkew` y `podAntiAffinity` se evalúan al programar, una vez, y se ignoran después | observado | [informe técnico §8.8](docs/informe-tecnico.md) |
| 9 | Trampas del entorno encontradas al ejecutar, ajenas al enunciado (red host-only, claves SSH del clon, rutas con espacios) | fuera del enunciado | [informe técnico §8.9](docs/informe-tecnico.md) |
| 10 | La VM que pide el enunciado (`B1s`) no se puede crear con Azure for Students: hay que descubrir el SKU disponible, y el que hay es ARM64 | trampa del proveedor | pasos [1](#paso-1--la-imagen-del-componente-multi-arquitectura), [15](#paso-15--el-nodo-remoto) |
| 11 | **Un nodo `Ready` no significa un clúster sano**: se observaron dos fallos (túnel del supervisor con 502, y MTU mal ajustada) con los tres nodos en `Ready` | hallazgo propio | paso [17](#paso-17--la-red-de-pods-atraviesa-la-vpn-de-extremo-a-extremo) |

---

## 9. Reproducción y estructura

El clúster se reconstruye desde cero con los scripts del repositorio; el procedimiento
completo, comando a comando, está en el [informe técnico, §6](docs/informe-tecnico.md).

```
lab 8/
├── README.md                          este entregable
├── docs/
│   ├── informe-tecnico.md             informe analítico extendido
│   ├── diagrams/*.svg                 las cuatro vistas arquitecturales
│   ├── screenshots/*                  las capturas de los 18 pasos
│   └── evidence/                      salidas en bruto de los experimentos
│       ├── 20261208-011249Z-fase1-lan/
│       ├── 20261208-013711Z-fase1-final/
│       └── 20261208-182114Z-fase2-hibrido/
├── reliability-component/             el componente replicado (FastAPI)
├── k8s/
│   ├── component-deployment.yaml      Replication + Hot Spare
│   ├── component-service.yaml         Service Discovery + Load Balancing
│   ├── fast-failover-patch.yaml       experimento del paso 14
│   └── spread-constraint-patch.yaml   reparto estricto entre nodos
└── scripts/
    ├── 00-create-vms.ps1              crea las VMs en VirtualBox
    ├── 10-install-server.sh           plano de control
    ├── 11-install-agent.sh            nodo trabajador
    ├── 12-prepare-clone.sh            corrige el clon (hostname, machine-id)
    ├── 13-configure-network.sh        IP estática de la LAN host-only
    ├── 30-create-azure-vm.ps1         VM en Azure, descubriendo SKU e imagen
    ├── 31-join-tailnet-inplace.sh     migración EN CALIENTE, sin desinstalar
    ├── 32-verify-pod-network.sh       verifica la red de pods (MTU incluida)
    ├── loadtest.sh                    evidencia del balanceo
    ├── availability-monitor.sh        continuidad durante el fallo
    ├── collect-evidence.sh            captura de evidencia
    ├── svgkit.py + diag0*.py          generan las cuatro vistas en SVG
    └── make-pdf.py                    genera el PDF de este documento
```
