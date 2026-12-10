# Laboratorio 8 — Reliability

> **Nota.** Este es el informe analitico extendido del laboratorio.
> El entregable es [`../README.md`](../README.md), que presenta el mismo
> trabajo como secuencia de pasos con evidencia grafica. Aqui se conserva
> el desarrollo argumentado de cada hallazgo.


**Software Architecture · 2026-II · Universidad Nacional de Colombia**
Docente: Jeisson Andrés Vergara Vargas

## Integrantes

**Daniel Acosta**

---

## 1. Resumen ejecutivo

Se desplegó y operó un **clúster Kubernetes (k3s)** con el fin de identificar, ejercitar y
evidenciar el **patrón arquitectural Cluster** y sus cuatro sub-patrones internos:
*Replication*, *Hot Spare*, *Service Discovery* e *Internal Load Balancing*.

El laboratorio se planteó en dos fases y **ambas se ejecutaron**. La **Fase 1** levantó dos
nodos sobre una LAN privada y sustenta la evidencia de los experimentos de fallo. La **Fase 2**
(§9 del enunciado, marcada allí como opcional) extendió el mismo clúster con un tercer nodo en
**Azure, a 4 500 km, unido por VPN WireGuard** y con **CPU de otra arquitectura** (ARM64 frente
a x86-64), sin reinstalar nada y sin tocar ni el Deployment ni el Service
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

**Resultado de la Fase 2.** El reparto del balanceador pasó a incluir el nodo remoto —`machine-a`
107, `machine-b` 53, `cloud-azure` 40 de 200 peticiones, 0 fallos— **sin que ningún manifiesto
mencione la nube ni la arquitectura de CPU**. El clúster no solo abstrae la ubicación de los
nodos: abstrae también su arquitectura ([§8.10](#810-la-vm-del-enunciado-no-se-puede-crear-en-azure-for-students-trampa-del-proveedor)).
El hallazgo más útil de esta fase es, sin embargo, negativo: un nodo puede salir `Ready` con la
red de pods completamente rota, de modo que `kubectl get nodes` **no sirve como criterio de
éxito** ([§8.11](#811-un-nodo-ready-no-significa-un-clúster-sano-hallazgo-propio)).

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
| **Replication** | `spec.replicas: 4`; el controlador **ReplicaSet** reconcilia continuamente el estado deseado contra el real | [`k8s/component-deployment.yaml`](../k8s/component-deployment.yaml) | [§7.3](#73-replication--reconciliación-del-replicaset) |
| **Hot Spare** | Las 4 réplicas están vivas y sirviendo; no hay primario ni standby. `podAntiAffinity` las reparte entre nodos distintos | [`k8s/component-deployment.yaml`](../k8s/component-deployment.yaml) | [§7.2](#72-fallo-de-nodo--hot-spare) y [§7.2 bis](#72-bis-caída-real-de-la-máquina) |
| **Service Discovery** | Objeto **Service**: IP virtual estable (ClusterIP) + registro en el DNS interno (CoreDNS) | [`k8s/component-service.yaml`](../k8s/component-service.yaml) | [§7.4](#74-service-discovery--resolución-dns) |
| **Internal Load Balancing** | **kube-proxy** programa reglas iptables en cada nodo para repartir entre los pods del selector | [`k8s/component-service.yaml`](../k8s/component-service.yaml) | [§7.1](#71-internal-load-balancing--reparto-de-peticiones) |

Los dos primeros se configuran en el **Deployment**; los dos últimos en el **Service**. Esa
separación es exactamente la que muestran las vistas arquitecturales de la sección siguiente.

Los cuatro se ejercitaron además sobre una topología **híbrida y heterogénea** —dos nodos
locales x86-64 y uno remoto ARM64 unido por VPN— sin cambiar una sola línea de los dos
manifiestos ([§7.6](#76-clúster-híbrido-con-el-nodo-en-la-nube)). Que los mismos cuatro
mecanismos sigan funcionando sin saber nada de la ubicación ni de la arquitectura de los nodos
es la propiedad que el patrón Cluster promete.

### 2.1. Vista de Descomposición

*Esta vista desglosa el patrón en sus partes hasta tocar fondo: de la abstracción
arquitectural al mecanismo concreto de Kubernetes, y de ahí al apartado de este informe que lo
mide. Es el índice de trazabilidad de la tabla anterior, dibujado.*

![Vista de Descomposición](diagrams/04-vista-descomposicion.svg)

La misma descomposición, en texto (los nodos marcados con «§» son evidencia medida, no
funcionalidades):

- **Patrón Cluster**
  - **Replication**
    - *Deployment* `replicas: 4` → `spec.replicas` · `selector: matchLabels`
    - *ReplicaSet controller* → reconciliación continua · [§7.3](#73-replication--reconciliación-del-replicaset): vuelve a 4/4
  - **Hot Spare**
    - *Réplicas calientes* → sin arranque en frío · [§7.2](#72-fallo-de-nodo--hot-spare): 356/356, 100 %
    - *Reparto entre nodos* → `podAntiAffinity` (preferred) · `topologySpreadConstraints maxSkew: 1`
    - *Desalojo y reprogramación* → taint `unreachable:NoExecute` · `tolerationSeconds` 300 → 20
  - **Service Discovery**
    - *CoreDNS* → registro del nombre lógico · [§7.4](#74-service-discovery--resolución-dns): `nslookup` resuelve el FQDN
    - *Service ClusterIP* → IP virtual estable · NodePort 30080
  - **Internal Load Balancing**
    - *kube-proxy iptables* → `statistic mode random probability` · [§7.1](#71-internal-load-balancing--reparto-de-peticiones): 200 peticiones repartidas
    - *EndpointSlice* → pool de pods `Ready` · [§7.6](#76-clúster-híbrido-con-el-nodo-en-la-nube): incluye `cloud-azure`
    - *readinessProbe* → `GET /healthz` cada 5 s · saca el pod del pool

Conviene fijarse en que **el Nivel 3 no contiene ningún componente escrito para este
laboratorio**. Son todos mecanismos que Kubernetes ya trae: el trabajo arquitectural no
consistió en construir el patrón sino en **configurarlo y demostrar que hace lo que promete**.
El único código propio del repositorio es el componente replicado, que no sabe nada de nada de
esto.

---

## 3. Vista de Despliegue

*Esta vista evidencia **Replication** y **Hot Spare**: muestra dónde está materialmente cada
réplica y por qué la pérdida de una máquina no puede llevarse todas.*

> El nodo `cloud-azure` y el plano del tailnet corresponden a la **Fase 2, ejecutada**
> ([§7.6](#76-clúster-híbrido-con-el-nodo-en-la-nube)). Los experimentos de fallo de §7.2 a
> §7.5 se midieron sobre la topología de dos nodos de la Fase 1, que es la que esta vista
> contiene si se omite `cloud-azure`.

![Vista de Despliegue](diagrams/01-vista-despliegue.svg)

**Lectura arquitectural.** Las 4 réplicas no están donde cayeron por azar: la regla
`podAntiAffinity` con `topologyKey: kubernetes.io/hostname` le indica al scheduler que
prefiera nodos distintos. Por eso **ningún fallo individual de máquina puede eliminar todas las
instancias** — que es, literalmente, la propiedad que el patrón Cluster promete. La regla es
`preferred` y no `required`: si solo quedara un nodo disponible, el scheduler seguiría
colocando pods en él en vez de dejarlos `Pending`. Es una preferencia de distribución, no una
restricción dura; prioriza disponibilidad sobre pureza de la distribución.

**Sobre las dos redes.** El clúster atraviesa dos planos de red distintos y sin embargo es un
único clúster. Conviene separarlos porque el enunciado los trata como uno solo y ahí está la
mitad de las dificultades de la Fase 2:

| Plano | Quién habla | Por dónde va | Qué flag lo gobierna |
|---|---|---|---|
| **Control** | kubelet ↔ apiserver | LAN para los nodos locales, tailnet para el remoto | `--node-ip`, `--advertise-address`, `--tls-san` |
| **Datos** | pod ↔ pod (VXLAN) | **tailnet, los tres nodos** | `--flannel-iface tailscale0` |

Los nodos locales conservan su `node-ip` de LAN, de modo que el `kubeconfig` del equipo Windows
siguió funcionando sin cambios y no hizo falta instalar Tailscale en Windows. El plano de datos,
en cambio, se movió **entero** al tailnet: es la única forma de que un pod de Bogotá y uno de
Chicago se vean, y es justo el flag que el enunciado omite
([§8.1](#81-92-omite---flannel-ifacetailscale0-bloqueante)).

Los tres nodos se unieron con el **mismo script**
([`scripts/31-join-tailnet-inplace.sh`](../scripts/31-join-tailnet-inplace.sh), parametrizado solo
por `ROLE`), lo que evidencia la afirmación del enunciado §9: *el clúster no distingue entre
nodos locales y remotos*.

---

## 4. Vista de Componentes y Conectores

*Esta vista evidencia **Service Discovery** e **Internal Load Balancing**: muestra cómo una
petición llega a una réplica sana sin que el cliente conozca ninguna dirección de pod.*

![Vista de Componentes y Conectores](diagrams/02-vista-componentes.svg)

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

### 4.1. Vista de Capas

*La vista anterior dice quién habla con quién. Esta dice quién **tiene permitido** hacerlo: la
relación `allowed-to-use` entre los seis niveles del clúster.*

![Vista de Capas](diagrams/03-vista-capas.svg)

Las capas están ordenadas por dependencia de uso, **no por ubicación física**: los seis niveles
conviven en las mismas tres máquinas. Dos restricciones merecen comentario porque son las que
sostienen la fiabilidad del conjunto:

**El State Tier tiene un único vecino.** Ni los controladores, ni el scheduler, ni el kubelet
tocan el datastore: todos pasan por el `kube-apiserver`, que valida, versiona y notifica cada
cambio. Esa es la razón de que el estado del clúster no pueda quedar inconsistente aunque un
nodo se apague en mitad de una escritura —que es exactamente lo que se provocó en
[§7.2 bis](#72-bis-caída-real-de-la-máquina)—. En el vocabulario del curso: el acceso al estado
está **encapsulado tras una única interfaz**, y esa decisión es anterior a cualquier mecanismo
de replicación.

**El Workload Tier no puede usar nada de lo que tiene debajo.** Un pod `reliability-component`
no sabe que existe un apiserver, ni un EndpointSlice, ni un nodo llamado `cloud-azure`. Esa
ignorancia no es una carencia: es **lo que permite reemplazarlo sin coordinación**. Si el pod
tuviera que registrarse o darse de baja, su muerte súbita —un `poweroff`, no un apagado
ordenado— dejaría el sistema inconsistente. Como no participa, el controlador puede sustituirlo
sin su cooperación.

La única flecha que rompe el orden estricto es la del salto de capa: CoreDNS y kube-proxy
**observan** el apiserver para enterarse de los Services y los EndpointSlices. Es una
dependencia real y conviene dibujarla en vez de disimularla, porque explica el retardo medido
en [§7.5](#75-línea-de-tiempo-de-la-recuperación): entre que un pod deja de estar `Ready` y que
kube-proxy deja de enrutarle tráfico hay una propagación, y esa propagación tiene coste.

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
claves de host de SSH; [`12-prepare-clone.sh`](../scripts/12-prepare-clone.sh) corrige las cinco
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

```powershell
winget install Microsoft.AzureCLI
az login
.\scripts\30-create-azure-vm.ps1            # descubre SKU, region e imagen; imprime la IP publica
```

El script **descubre** la SKU en vez de fijarla, y no es sobreingeniería: ver
[§8.10](#810-la-vm-del-enunciado-no-se-puede-crear-en-azure-for-students-trampa-del-proveedor).
Resultado real en esta ejecución:

| | valor |
|---|---|
| suscripción | `Azure for Students` (no la institucional) |
| región | `northcentralus` |
| SKU | `Standard_B2pts_v2` — **ARM64**, 2 vCPU / 1 GB |
| imagen | `Canonical:ubuntu-24_04-lts:server-arm64:latest` |

Después, el **mismo** script en los tres nodos:

```bash
# machine-a (control plane)
ROLE=server TS_AUTHKEY=tskey-auth-xxxxx bash ~/31-join-tailnet-inplace.sh

# machine-b
ROLE=agent  TS_AUTHKEY=tskey-auth-xxxxx bash ~/31-join-tailnet-inplace.sh

# cloud-azure
ROLE=cloud  TS_AUTHKEY=tskey-auth-xxxxx \
  SERVER_TS_IP=<ip-tailscale-de-machine-a> K3S_TOKEN='<token>' \
  bash ~/31-join-tailnet-inplace.sh
```

```bash
# La verificacion que de verdad importa (§8.11): el ping no basta
bash scripts/32-verify-pod-network.sh
```

> **Cuenta de Tailscale.** Tailscale agrupa las cuentas por **dominio de correo**: entrar con
> un correo institucional mete el nodo en el tailnet de la institución, que puede estar lleno
> o sin facturación activa (`The <dominio> tailnet has reached the maximum number of users`).
> Hay que registrarse con una cuenta **personal** (Google o GitHub), que crea un tailnet propio
> con 100 dispositivos gratis.

> **Coste.** Al terminar, borrar todo para no consumir crédito:
> ```powershell
> az group delete --name lab8-reliability --yes --no-wait
> ```


---

## 7. Evidencia

> Las capturas en bruto están en [`docs/evidence/`](evidence/), generadas con
> [`scripts/collect-evidence.sh`](../scripts/collect-evidence.sh). Tres lotes:
> [`…-fase1-lan`](evidence/20261208-011249Z-fase1-lan/) (estado inicial y experimentos),
> [`…-fase1-final`](evidence/20261208-013711Z-fase1-final/) (tras los fallos) y
> [`…-fase2-hibrido`](evidence/20261208-182114Z-fase2-hibrido/) (clúster con el nodo en la
> nube). Los ficheros `19-` a `27-` del último lote se capturaron a mano con los scripts `3x`.

### 7.0. Estado del clúster

Fase 1, LAN host-only. Capturado en
[`docs/evidence/20261208-011249Z-fase1-lan/`](evidence/20261208-011249Z-fase1-lan/).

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

Fichero: [`13-loadtest.txt`](evidence/20261208-011249Z-fase1-lan/13-loadtest.txt).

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

Ficheros: [`12-loadtest.txt`](evidence/20261208-013711Z-fase1-final/12-loadtest.txt) ·
[`13-loadtest-200.txt`](evidence/20261208-013711Z-fase1-final/13-loadtest-200.txt).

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
[`15-availability-defaults.txt`](evidence/20261208-011249Z-fase1-lan/15-availability-defaults.txt).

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
[`18-endpoints-durante-fallo.txt`](evidence/20261208-011249Z-fase1-lan/18-endpoints-durante-fallo.txt).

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

Ficheros: [`23-availability-crash.txt`](evidence/20261208-011249Z-fase1-lan/23-availability-crash.txt) ·
[`24-timeline-crash.txt`](evidence/20261208-011249Z-fase1-lan/24-timeline-crash.txt).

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
[`14-replication-delete-pod.txt`](evidence/20261208-011249Z-fase1-lan/14-replication-delete-pod.txt).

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

Fichero completo: [`11-dns.txt`](evidence/20261208-011249Z-fase1-lan/11-dns.txt).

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

Fichero completo: [`19-events.txt`](evidence/20261208-011249Z-fase1-lan/19-events.txt).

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

Ficheros: [`21-availability-fast.txt`](evidence/20261208-011249Z-fase1-lan/21-availability-fast.txt) ·
[`22-timeline-fast.txt`](evidence/20261208-011249Z-fase1-lan/22-timeline-fast.txt).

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

Evidencia en [`docs/evidence/20261208-182114Z-fase2-hibrido/`](evidence/20261208-182114Z-fase2-hibrido/).

#### 7.6.1. El clúster de la Fase 1 sigue siendo el mismo

El enunciado §9.2 manda desinstalar k3s en todos los nodos. No se hizo: se reconfiguró **en
caliente** ([§8.4](#84-92-y-94-se-contradicen-inconsistencia-interna)). La prueba de que no se
reaplicó nada es la fecha de creación del Deployment, 17 horas anterior:

```
$ kubectl get deployment component-deployment -o jsonpath=... creationTimestamp
2026-12-08T01:09:43Z

$ kubectl get nodes -o wide
NAME          STATUS   ROLES           AGE   VERSION        INTERNAL-IP     OS-IMAGE             KERNEL-VERSION
cloud-azure   Ready    <none>          29m   v1.37.3+k3s1   100.113.21.69   Ubuntu 24.04.5 LTS   7.0.0-1020-azure (arm64)
machine-a     Ready    control-plane   17h   v1.37.3+k3s1   192.168.56.10   Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)
machine-b     Ready    <none>          17h   v1.37.3+k3s1   192.168.56.11   Ubuntu 24.04.5 LTS   6.8.0-155-generic (amd64)
```

Dos cosas que leer en esa tabla. La `INTERNAL-IP` del nodo remoto es una **IP del tailnet**
(`100.64.0.0/10`), no una IP enrutable: el nodo no tiene ninguna dirección por la que machine-a
pueda alcanzarlo salvo a través de la VPN. Y la columna `KERNEL-VERSION` dice **`arm64`** en un
clúster cuyos otros dos nodos son `amd64`
([§8.10](#810-la-vm-del-enunciado-no-se-puede-crear-en-azure-for-students-trampa-del-proveedor)).

Ficheros: [`21-cluster-hibrido.txt`](evidence/20261208-182114Z-fase2-hibrido/21-cluster-hibrido.txt),
[`01-nodes.txt`](evidence/20261208-182114Z-fase2-hibrido/01-nodes.txt).

#### 7.6.2. La red de pods, verificada de verdad

Este paso es el que separa «parece que funciona» de «funciona», y por eso tiene su propio
script ([`scripts/32-verify-pod-network.sh`](../scripts/32-verify-pod-network.sh)). El motivo está
en [§8.11](#811-un-nodo-ready-no-significa-un-clúster-sano-hallazgo-propio): los tres nodos
salían `Ready` mientras la red de pods estaba rota.

```
[2/4] MTU efectiva dentro de cada pod
      cloud-azure    eth0 MTU = 1230
      machine-a      eth0 MTU = 1230
      machine-b      eth0 MTU = 1230
      OK: la MTU es la misma en todos los nodos

[3/4] Conectividad pod a pod (ping entre todos los pares)      -> 6/6 OK
[4/4] Transferencia TCP de 1024 KB entre nodos distintos
      machine-a      -> cloud-azure    1048576 bytes  OK
      machine-b      -> cloud-azure    1048576 bytes  OK
      cloud-azure    -> machine-a      1048576 bytes  OK
      machine-b      -> machine-a      1048576 bytes  OK
      cloud-azure    -> machine-b      1048576 bytes  OK
      machine-a      -> machine-b      1048576 bytes  OK

=== Veredicto ===
  RED DE PODS CORRECTA entre todos los nodos, incluidos los paquetes grandes.
```

El 1230 no es un número arbitrario: `tailscale0` tiene MTU 1280 y flannel encapsula en VXLAN,
que resta 50 bytes. Que coincida en los tres nodos es lo que garantiza que ningún extremo emita
paquetes que el otro no pueda recibir. La transferencia de 1 MB está ahí porque **el ping no
detecta un fallo de MTU**: con 64 bytes pasa siempre.

Fichero: [`20-red-de-pods.txt`](evidence/20261208-182114Z-fase2-hibrido/20-red-de-pods.txt).

#### 7.6.3. El criterio de éxito del §9.4: el nodo remoto entra al pool de balanceo

Sin tocar el Deployment ni el Service, basta recrear los pods para que el scheduler use el
nuevo nodo. Después, 200 peticiones contra el **mismo** `NodePort` de siempre,
`http://192.168.56.10:30080`:

```
=== Reparto por POD (Replication + Load Balancing) ===
    57  component-deployment-6d8c7d657b-gvbkh     machine-a
    53  component-deployment-6d8c7d657b-kjgv5     machine-b
    50  component-deployment-6d8c7d657b-9ffl8     machine-a
    40  component-deployment-6d8c7d657b-xq656     cloud-azure

=== Reparto por NODO (Hot Spare entre nodos) ===
   107  machine-a
    53  machine-b
    40  cloud-azure

=== Resumen ===
  peticiones OK   : 200/200
  fallidas        : 0
  pods distintos  : 4
  nodos distintos : 3
```

Y la respuesta HTTP lo dice en texto, porque el pod publica su nodo por *downward API*
([§8.6](#86-mejoras-aplicadas-al-manifiesto)):

```json
{"message":"Hello from the cluster!","host":"component-deployment-6d8c7d657b-xq656","node":"cloud-azure"}
```

**Esto es el §9.4 del enunciado, verificado.** El cliente apunta a una IP de la LAN de
VirtualBox; una de cada cinco respuestas la genera un proceso en un servidor ARM de Microsoft
en Illinois, y el cliente no tiene forma de notarlo. Ningún manifiesto del repositorio menciona
Azure, ni el tailnet, ni la arquitectura de CPU: el nodo remoto entró al pool porque para el
scheduler y para kube-proxy es **un recurso más del mismo tipo**.

Ficheros: [`25-curl-hibrido.txt`](evidence/20261208-182114Z-fase2-hibrido/25-curl-hibrido.txt),
[`26-loadtest-hibrido.txt`](evidence/20261208-182114Z-fase2-hibrido/26-loadtest-hibrido.txt).

#### 7.6.4. Lo que la abstracción no puede ocultar: la latencia

El clúster abstrae la ubicación del nodo, pero no la física. Medido desde `machine-a`:

| Destino | Ruta | RTT medio |
|---|---|---|
| `machine-b` 192.168.56.11 | LAN host-only | **1,06 ms** |
| `machine-b` 100.103.95.51 | tailnet (misma máquina, otra ruta) | 19,3 ms |
| `cloud-azure` 100.113.21.69 | tailnet, Bogotá → Illinois | **121,8 ms** |

```
$ tailscale status
100.120.100.88  machine-a    linux  -
100.113.21.69   cloud-azure  linux  active; direct 65.52.233.11:41641
100.103.95.51   machine-b    linux  active; direct 192.168.56.11:41641
```

Hay tres lecturas arquitecturales en esa tabla:

1. **115× más latencia** hacia el nodo remoto. El balanceo de kube-proxy es aleatorio y
   **ciego a la latencia**: no prefiere el pod cercano, así que ~20 % de las peticiones pagan
   120 ms extra. Un clúster realmente multirregión necesita *topology aware routing*
   (`service.kubernetes.io/topology-mode: Auto`), que es exactamente la pieza que el patrón
   Cluster **no** incluye y que esta topología hace visible.
2. La conexión a `cloud-azure` es **`direct`**, no por relay: WireGuard perforó el NAT y el
   tráfico no pasa por servidores de Tailscale. La VPN no es un intermediario en el camino de
   datos; solo lo fue durante el establecimiento.
3. La fila de `machine-b` muestra que Tailscale eligió como ruta directa **la propia LAN
   host-only** (`direct 192.168.56.11:41641`). El sobrecoste de 1 ms a 19 ms es el cifrado
   WireGuard más la encapsulación, no un desvío geográfico — y es el precio que paga **todo**
   el tráfico pod-a-pod del clúster por haber movido el plano de datos al tailnet.

Fichero: [`27-latencia.txt`](evidence/20261208-182114Z-fase2-hibrido/27-latencia.txt).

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
([`scripts/20-join-tailnet.sh`](../scripts/20-join-tailnet.sh)).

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
[`k8s/fast-failover-patch.yaml`](../k8s/fast-failover-patch.yaml), que baja `tolerationSeconds` a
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

**Corrección:** [`scripts/loadtest.sh`](../scripts/loadtest.sh) lanza 40 peticiones y presenta un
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

**Corrección, verificada:** el paso destructivo **no hace falta**. Volver a ejecutar el
instalador de k3s con flags distintos **reconfigura el servicio en su sitio** sin tocar
`/var/lib/rancher/k3s`, porque lo único que reescribe es la unidad de systemd. Eso es lo que
hace [`scripts/31-join-tailnet-inplace.sh`](../scripts/31-join-tailnet-inplace.sh), con
`INSTALL_K3S_SKIP_DOWNLOAD=true` para no volver a bajar el binario.

El único estado que sí hay que invalidar a mano es el **certificado del apiserver**: añadir un
`--tls-san` no basta con reiniciar, porque `dynamiclistener` lo tiene cacheado en dos sitios a
la vez. La secuencia correcta es parar k3s, borrar
`/var/lib/rancher/k3s/server/tls/dynamic-cert.json`, arrancar, borrar el secreto
`kube-system/k3s-serving` y reiniciar.

Así el §9.4 pasa de ser una afirmación contradictoria a ser **literalmente cierta**: el nodo
nuevo se unió a un clúster cuyo Deployment conserva su `creationTimestamp` de 17 horas antes
([§7.6.1](#761-el-clúster-de-la-fase-1-sigue-siendo-el-mismo)). Se conserva
[`scripts/20-join-tailnet.sh`](../scripts/20-join-tailnet.sh) como implementación del camino
literal del enunciado, por si la migración en caliente falla.

Dicho lo cual, el enunciado tiene razón en lo de fondo: que **se pueda** reconstruir el clúster
entero desde `k8s/` con dos comandos es una propiedad arquitectural, no un consuelo. Lo que no
es cierto es que haya que hacerlo.

### 8.5. Clonar una VM duplica el `machine-id` *(trampa de implementación)*

No es un error del enunciado —que asume dos máquinas físicas distintas— sino una consecuencia
de modelar los nodos como VMs clonadas. Un clon de VirtualBox es una copia byte a byte del
disco y hereda `/etc/machine-id`. Dos nodos con el mismo `machine-id` hacen que los kubelet
**peleen por el mismo registro de nodo**: el clúster muestra un solo nodo parpadeando entre
`Ready` y `NotReady`, o pods que desaparecen sin explicación aparente.

**Corrección:** [`scripts/12-prepare-clone.sh`](../scripts/12-prepare-clone.sh) regenera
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

### 8.8. Ninguna regla de reparto reequilibra pods ya en marcha *(observado; corrección parcial)*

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

**Corrección aplicada:** [`k8s/spread-constraint-patch.yaml`](../k8s/spread-constraint-patch.yaml)
añade un `topologySpreadConstraints` con `maxSkew: 1` y `whenUnsatisfiable: DoNotSchedule`.
A diferencia de la anti-afinidad, el scheduler lo evalúa contra el **conjunto completo** de
pods del selector en vez de pod a pod. Sobre dos nodos funcionó:

```
=== Antes: reparto sesgado tras el rolling update (anti-afinidad 'preferred') ===
      1 machine-a
      3 machine-b

$ kubectl patch deployment component-deployment --patch-file k8s/spread-constraint-patch.yaml

=== Despues: topologySpreadConstraints maxSkew=1 / DoNotSchedule ===
      2 machine-a
      2 machine-b
```

Fichero: [`25-topology-spread.txt`](evidence/20261208-011249Z-fase1-lan/25-topology-spread.txt).

#### Pero la corrección tampoco reequilibra: lo que mostró el tercer nodo

Al añadir `cloud-azure` quedó claro que ese 2/2 fue un resultado afortunado, no una garantía.
Con el `topologySpreadConstraints` **ya presente** en el Deployment, un `kubectl rollout
restart` sobre tres nodos dejó esto:

```
A) Tras 'kubectl rollout restart'  (los pods viejos todavia ocupaban nodos):
      2 cloud-azure
      2 machine-b
      0 machine-a          <- skew = 2, VIOLA maxSkew=1

B) Tras borrar los 4 pods a la vez (programacion desde cero):
      2 machine-a
      1 machine-b
      1 cloud-azure
                            <- skew = 1, se respeta
```

El resultado B descarta las dos explicaciones triviales: `machine-a` **no tiene taints** y
**tenía capacidad de sobra** —acabó alojando dos pods minutos después—. Lo que ocurre es que
`maxSkew` se evalúa **en el instante en que se admite cada pod nuevo, contra el estado de ese
instante**, y durante un rolling update ese estado incluye los pods viejos que aún no han
muerto. Al arrancar, `machine-a` tenía 2 pods y `cloud-azure` ninguno; el scheduler colocó los
nuevos donde había hueco, y cuando los viejos de `machine-a` terminaron, **nada volvió a mirar
el reparto**.

**La conclusión general, que es el hallazgo útil:** `podAntiAffinity` y
`topologySpreadConstraints` son **restricciones de admisión, no controladores**. Las dos llevan
`IgnoredDuringExecution` de hecho, aunque solo una lo lleve en el nombre. Kubernetes **no trae
ningún reequilibrador continuo**: esa función la cumple el
[Descheduler](https://github.com/kubernetes-sigs/descheduler), un componente externo de SIG
Scheduling que desaloja pods para que el scheduler los vuelva a colocar. Es decir, el patrón
Cluster tal como Kubernetes lo implementa garantiza el **número** de réplicas de forma continua
(el ReplicaSet sí es un controlador con bucle de reconciliación), pero **no su distribución**.

Esto importa para el Hot Spare: un clúster puede ir degradando su tolerancia a fallos
actualización tras actualización sin que ninguna alarma salte, porque `replicas: 4` sigue
cumpliéndose. En el estado A, apagar `machine-b` y `cloud-azure` habría dejado el servicio a
cero teniendo un nodo sano y vacío.

El precio de `DoNotSchedule` es, además, que es un **requisito duro**: si solo quedara un nodo
disponible, algunas réplicas se quedarían `Pending` en vez de amontonarse. Es la decisión
correcta para el objetivo del Hot Spare —que ningún nodo concentre el servicio— pero es una
decisión, no un ajuste neutro.

Fichero: [`24-reparto-rolling-vs-limpio.txt`](evidence/20261208-182114Z-fase2-hibrido/24-reparto-rolling-vs-limpio.txt).

### 8.9. Trampas del entorno encontradas al ejecutar *(fuera del enunciado)*

El enunciado da por hecho dos máquinas Ubuntu ya instaladas y accesibles. Montarlas desde
Windows 11 + VirtualBox 7.2 reveló seis obstáculos que costaron tiempo real y cuya
corrección está incorporada a los scripts:

| Síntoma | Causa | Corrección |
|---|---|---|
| La VM recién instalada acepta la conexión TCP en el puerto reenviado, pero la corta de inmediato (`Error reading SSH protocol banner`) | La plantilla de autoinstall de VirtualBox **no instala `openssh-server`**; el instalador gráfico sí lo ofrece como casilla. `dpkg -l \| grep -c openssh-server` devolvía `0` | `--post-install-command="apt-get install -y openssh-server"` en [`00-create-vms.ps1`](../scripts/00-create-vms.ps1) |
| Durante la instalación, el puerto 2222 ya responde con un banner SSH válido | El **instalador en vivo** de Ubuntu ejecuta su propio `sshd`. Confundirlo con el sistema instalado lleva a configurar la máquina equivocada | La señal fiable es el **cambio de clave de host**; el script de bootstrap además aborta si la raíz es `squashfs`/`overlay` |
| `VBoxManage clonevm ... --mac-address-policy AllGenerateNew` falla con `Unknown option` | VirtualBox 7.2 retiró esa opción de `clonevm` (sigue existiendo en `import`). El valor por defecto ya es regenerar todas las MAC; conservarlas exige `--options=keepallmacs` | se eliminó el flag |
| `kubectl --kubeconfig "D:\lab 8\.kube\config" get nodes` falla con `error: open C:\Users\<usuario>\.kube\config: The system cannot find the path specified` | El `kubectl.exe` que distribuye **Docker Desktop** abre la ruta por defecto *antes* de procesar `--kubeconfig` o `$env:KUBECONFIG`, y aborta si ese directorio no existe, aunque el kubeconfig indicado sea válido | [`get-kubeconfig.ps1`](../scripts/get-kubeconfig.ps1) crea `%USERPROFILE%\.kube\` vacío |
| `kubectl exec pod -- cat /sys/class/net/eth0/mtu` responde `No such file or directory`, con una ruta absurda: `cat D:/Git/sys/class/net/eth0/mtu` | Git Bash (MSYS) **traduce a ruta Windows cualquier argumento que parezca una ruta Unix** antes de entregarlo a un ejecutable nativo. `kubectl.exe` lo es, así que el argumento llega ya corrompido al contenedor —que es Linux— y el error **aparenta ser del pod** | `MSYS_NO_PATHCONV=1` y `MSYS2_ARG_CONV_EXCL='*'` al principio de [`32-verify-pod-network.sh`](../scripts/32-verify-pod-network.sh) |
| `kubectl exec pod -- sh -c "nc -l -p 9999 > /tmp/recv &"` no retorna nunca (10 min de cuelgue) | `kubectl exec` **no cierra la sesión mientras algún proceso mantenga abiertos sus descriptores**, y un `&` dentro del contenedor los hereda. Poner el proceso en segundo plano *dentro* del pod es justo lo que no funciona | se pone en segundo plano **el propio `kubectl exec`**, desde el lado del host |

Las dos primeras tienen el mismo trasfondo y merecen subrayarse: **un canal que responde no
es un canal que sirva**. Es la misma distinción que el laboratorio enseña con el
`readinessProbe` (un pod `Running` no es un pod listo) aplicada al entorno de provisión.

### 8.10. La VM del enunciado no se puede crear en Azure for Students *(trampa del proveedor)*

El §9.1 del enunciado dice simplemente «crear una VM pequeña en la nube». En la práctica, con
una suscripción Azure for Students real, se encadenaron **tres obstáculos**, ninguno de los
cuales se anuncia como tal:

| Síntoma | Causa | Corrección |
|---|---|---|
| `AuthorizationFailed ... does not have authorization to perform action 'Microsoft.Resources/subscriptions/resourcegroups/write'` | Una cuenta institucional ve **dos** suscripciones: la que administra la universidad y la personal de Azure for Students. `az login` deja por defecto la institucional, donde el estudiante no puede ni crear un grupo de recursos. El mensaje no insinúa en ningún momento que el problema sea estar en la suscripción equivocada | el script selecciona `Azure for Students` por nombre |
| `Standard_B1s`, `B1ms`, `B2s` → `NotAvailableForSubscription` **en todas las regiones probadas** (12) | Azure ha retirado las SKUs de la serie B original para suscripciones de estudiante y prueba | el script consulta `az vm list-skus` y elige la primera candidata **sin restricciones**, en vez de fijar una |
| `No se encontro ninguna imagen de Ubuntu 24.04 de Canonical` | Para 24.04 el nombre largo está en el **offer** (`ubuntu-24_04-lts`) y el SKU es simplemente `server`. En 22.04 era al revés (`0001-com-ubuntu-server-jammy`), así que el filtro heredado de ejemplos antiguos no encuentra nada | se usa el alias `Ubuntu2404`, con la URN por offer como respaldo |

Hubo además un cuarto fallo, propio del entorno y no de Azure: `az` escribe avisos por
**stderr** aunque el comando termine con éxito. Capturarlos con `2>&1` para poder mostrarlos
los mezcla con la salida estándar, y el `ConvertFrom-Json` siguiente revienta con
`Primitivo JSON no valido: WARNING` — justo después de que la VM se haya creado
correctamente. La corrección es mandar stderr a un fichero aparte. **Es el mismo error de
raíz que ya se había corregido en los scripts de Docker** ([§8.9](#89-trampas-del-entorno-encontradas-al-ejecutar-fuera-del-enunciado)):
tratar la salida de diagnóstico de una herramienta como si fuera su resultado.

#### El resultado inesperado: un clúster heterogéneo

Lo único disponible para esta suscripción eran SKUs ARM (`B2pts_v2`, Ampere) o AMD
(`B2ats_v2`). Se eligió **ARM a propósito**, y eso convirtió una limitación en evidencia:

```
machine-a     x86_64     VirtualBox, Bogotá
machine-b     x86_64     VirtualBox, Bogotá
cloud-azure   aarch64    Azure northcentralus
```

El mismo Deployment, con la misma línea `image:`, corre en las tres. Funciona porque en la
Fase 1 la imagen se publicó multi-arquitectura
([§6.1](#61-imagen-del-componente)) — una decisión tomada «por si acaso» que aquí resultó
ser la que hizo posible la Fase 2 sin reconstruir nada.

Es un refuerzo del punto central del §9 del enunciado. El clúster no solo abstrae la
**ubicación** de los nodos; abstrae también su **arquitectura de CPU**. Para el scheduler y
para kube-proxy, `cloud-azure` es un recurso más del pool, y el `nodeSelector` que haría falta
para distinguirlo sencillamente no existe en ningún manifiesto.

### 8.11. Un nodo `Ready` no significa un clúster sano *(hallazgo propio)*

El enunciado §9.4 propone como verificación `kubectl get nodes`. **No es suficiente**, y este
fue el hallazgo más costoso de toda la práctica: el clúster mostró tres nodos `Ready` durante
los dos fallos que siguen, uno de ellos silencioso.

`Ready` lo escribe el **kubelet**, que publica su estado hacia el apiserver por el puerto 6443.
Prueba una sola dirección de un solo canal. No dice nada de los otros dos caminos que un
clúster necesita.

#### Fallo 1: el túnel inverso del apiserver (`502 Bad Gateway`)

Con los tres nodos `Ready` y la red de pods funcionando, cualquier `kubectl exec` o
`kubectl logs` contra un pod de `cloud-azure` fallaba:

```
error: unable to upgrade connection: error dialing backend: proxy error from
127.0.0.1:6443 while dialing 100.113.21.69:10250, code 502: 502 Bad Gateway
```

y en el registro del servidor, la frase que lo explica:

```
failed to find Session for client cloud-azure
```

El apiserver **no marca directamente** al kubelet en un agente k3s. Es el agente el que abre
un túnel websocket *saliente* hacia el supervisor (`remotedialer`), y el apiserver viaja de
vuelta por dentro de esa sesión. La dirección a la que el agente abre ese túnel no se deduce
del `--server` de su línea de comandos, sino del **`--advertise-address` que el servidor
anuncia**. Como `machine-a` anunciaba su IP de LAN `192.168.56.10`, el agente de Azure intentaba
abrir el túnel contra una dirección privada inalcanzable desde Illinois. Nunca registró
sesión, y el nodo seguía `Ready` porque la dirección kubelet → apiserver, que es la que
publica el estado, sí funcionaba por el tailnet.

**Corrección:** separar los dos valores, que el enunciado trata como uno.
`--node-ip` se queda en la LAN (para que el `kubeconfig` de Windows siga funcionando) y
`--advertise-address` pasa a la IP del tailnet (para que el túnel sea alcanzable desde
cualquier nodo). Ambas direcciones se añaden como `--tls-san`.

El síntoma es engañoso justamente porque es **parcial**: `kubectl get/apply/describe` funcionan,
los pods arrancan, el `readinessProbe` pasa y el balanceo reparte. Solo se rompe lo que
atraviesa el túnel inverso: `exec`, `logs`, `port-forward`, `attach` y las métricas.

#### Fallo 2: la MTU, silenciosa y parcial

El segundo es peor, porque no produce ningún error. `tailscale0` tiene MTU 1280 y flannel resta
50 por la encapsulación VXLAN, de modo que los pods deben quedar en **1230**. Si flannel no
detecta la interfaz correcta y conserva 1450, **los paquetes pequeños pasan y los grandes se
descartan**. El resultado es desconcertante: `curl` a una respuesta JSON corta funciona
perfectamente, el health check pasa, el nodo está `Ready`, y cualquier transferencia grande se
queda colgada sin mensaje.

Ningún `ping` detecta esto: 64 bytes pasan siempre.

#### La corrección de método

De ahí que la verificación de la Fase 2 no sea un comando sino un script,
[`scripts/32-verify-pod-network.sh`](../scripts/32-verify-pod-network.sh), que comprueba las tres
cosas que `Ready` no cubre:

| Comprueba | Con qué | Qué fallo destapa |
|---|---|---|
| Túnel inverso apiserver → kubelet | cualquier `kubectl exec` | el `502` del fallo 1 |
| Plano de datos VXLAN | `ping` entre todos los pares de pods | `--flannel-iface` mal puesto |
| **MTU coherente** | transferencia TCP de **1 MB** entre nodos | el fallo silencioso 2 |

Comparar los dos ficheros es la evidencia: la ejecución fallida
([`19-red-de-pods-FALLO.txt`](evidence/20261208-182114Z-fase2-hibrido/19-red-de-pods-FALLO.txt))
frente a la correcta
([`20-red-de-pods.txt`](evidence/20261208-182114Z-fase2-hibrido/20-red-de-pods.txt)).
En la primera coexistían tres averías distintas —el `502`, la MTU ilegíble por la conversión de
rutas de MSYS y el cuelgue del `nc` en segundo plano
([§8.9](#89-trampas-del-entorno-encontradas-al-ejecutar-fuera-del-enunciado))— y, aun así,
`kubectl get nodes` decía que todo estaba bien.

**El principio es el mismo que el laboratorio enseña con el `readinessProbe`**, aplicado un
nivel más arriba: *un proceso que responde no es un proceso que sirva*. Para un pod lo resuelve
la sonda de disponibilidad; para un nodo, `Ready` es precisamente la sonda ingenua contra la
que el laboratorio advierte— y es la que el enunciado propone como criterio de éxito.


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
│   ├── 20-join-tailnet.sh             §9 — camino literal del enunciado (plan B)
│   ├── 30-create-azure-vm.ps1         §9.1 — VM en Azure, descubriendo SKU e imagen
│   ├── 31-join-tailnet-inplace.sh     §9.2 — migracion EN CALIENTE, sin desinstalar
│   ├── 32-verify-pod-network.sh       verifica la red de pods de verdad (MTU incluida)
│   ├── build-and-push.ps1             opcion A: imagen multi-arch a Docker Hub
│   ├── export-image.ps1               opcion B: exporta a .tar, sin registro
│   ├── import-image.sh                opcion B: importa en containerd de k3s
│   ├── _docker-common.ps1             helpers de Docker compartidos
│   ├── get-kubeconfig.ps1             operar el clúster desde Windows
│   ├── copy-scripts.ps1               despliega los .sh por SSH
│   ├── validate-manifests.py         consistencia Deployment <-> Service
│   ├── make-pdf.py                   genera el PDF del entregable desde este README
│   ├── svgkit.py                     primitivas SVG de la notacion del curso
│   ├── diag01_despliegue.py          genera la vista de despliegue
│   ├── diag02_componentes.py         genera la vista de componentes y conectores
│   ├── diag03_capas.py               genera la vista de capas
│   ├── diag04_descomposicion.py      genera la vista de descomposicion
│   ├── loadtest.sh                    §7.1 — evidencia del balanceo
│   ├── availability-monitor.sh        §8 — continuidad durante el fallo
│   └── collect-evidence.sh            §10.2 — captura de evidencia
├── docs/diagrams/                     las cuatro vistas, en SVG vectorial
│   ├── 01-vista-despliegue.svg        §3
│   ├── 02-vista-componentes.svg       §4
│   ├── 03-vista-capas.svg             §4.1
│   └── 04-vista-descomposicion.svg    §2.1
├── docs/evidence/                     salidas capturadas
│   ├── 20261208-011249Z-fase1-lan/    estado inicial y experimentos de fallo
│   ├── 20261208-013711Z-fase1-final/  estado tras los fallos
│   └── 20261208-182114Z-fase2-hibrido/ cluster con el nodo en la nube
└── Laboratorio8-Reliability-DanielAcosta.pdf   este informe, para entregar
```

---

## 10. Referencias

- [k3s — Requirements](https://docs.k3s.io/installation/requirements) · mínimos de hardware y puertos
- [k3s — Distributed hybrid or multicloud cluster](https://docs.k3s.io/networking/distributed-multicloud) · integración con Tailscale
- [Kubernetes — Taints and Tolerations](https://kubernetes.io/docs/concepts/scheduling-eviction/taint-and-toleration/) · `tolerationSeconds` y desalojo
- [Kubernetes — Service / Virtual IPs](https://kubernetes.io/docs/reference/networking/virtual-ips/) · modos de kube-proxy
- [Kubernetes — Assigning Pods to Nodes](https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/) · anti-afinidad
- [Tailscale](https://tailscale.com/kb/1017/install) · instalación en Linux
