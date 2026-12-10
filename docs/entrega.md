# Laboratorio 8 — Reliability

**Software Architecture · 2026-II · Universidad Nacional de Colombia**
Docente: Jeisson Andrés Vergara Vargas

## Integrantes

**Daniel Acosta**

---

## 1. Vistas arquitecturales

### 1.1. Vista de Descomposición

![Vista de Descomposición](diagrams/04-vista-descomposicion.svg)

### 1.2. Vista de Despliegue

![Vista de Despliegue](diagrams/01-vista-despliegue.svg)

### 1.3. Vista de Componentes y Conectores

![Vista de Componentes y Conectores](diagrams/02-vista-componentes.svg)

### 1.4. Vista de Capas

![Vista de Capas](diagrams/03-vista-capas.svg)

---

## 2. Montaje del clúster

### Paso 1 — La imagen del componente, multi-arquitectura

```powershell
docker buildx imagetools inspect danielxp13/reliability-component:v1
```

![Manifiesto de la imagen con sus dos plataformas](screenshots/01-imagen-multiarch.jpeg)

El manifiesto de la imagen declara dos plataformas, `linux/amd64` y `linux/arm64`, de modo
que la misma imagen sirve para máquinas de arquitectura distinta. Es lo que permitirá, más
adelante, que un nodo ARM en la nube ejecute el mismo despliegue sin modificarlo.

### Paso 2 — Las máquinas virtuales

![Las dos máquinas virtuales en ejecución](screenshots/02-virtualbox-vms.png)

Las dos máquinas virtuales en ejecución, con Ubuntu 24.04 LTS, 2560 MB de RAM y 2
procesadores cada una. Son el sustrato físico del clúster: dos máquinas independientes, que
es la condición mínima para que la caída de una no se lleve el servicio.

### Paso 3 — La configuración del plano de control

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.10 "systemctl cat k3s | grep -A 18 '^ExecStart=/usr/local/bin/k3s'"
```

![Parámetros de arranque del plano de control](screenshots/03-k3s-server-flags.png)

Los parámetros con los que arranca el plano de control gobiernan dos planos independientes:
la dirección del nodo mantiene el control en la red local, mientras la interfaz de red
`tailscale0` lleva el tráfico entre réplicas por el túnel de la VPN. Se ven también las dos
direcciones para las que vale el certificado, la local y la de la VPN.

### Paso 4 — La configuración del nodo trabajador

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.11 "systemctl cat k3s-agent | grep -A 14 '^ExecStart=/usr/local/bin/k3s' | sed 's/K10[A-Za-z0-9:]*/<token-redactado>/'"
```

![Parámetros de arranque del nodo trabajador, con el token tachado](screenshots/04-k3s-agent-flags.png)

Un nodo trabajador se configura con dos datos más que el servidor: a quién obedece y con qué
credencial. Esa credencial aparece tachada en la captura porque es la clave con la que
cualquiera podría unir una máquina al clúster. La interfaz de red para el tráfico entre
réplicas es la misma que en el plano de control.

### Paso 5 — El clúster completo

```powershell
kubectl get nodes -o wide
kubectl get pods -o wide
kubectl get svc component-service
```

![Tres nodos disponibles, cuatro réplicas y el servicio con su dirección estable](screenshots/05-cluster-completo.jpeg)

Tres nodos disponibles, cuatro réplicas repartidas entre ellos y un servicio con dirección
estable. El tercer nodo corre sobre ARM64 frente al x86-64 de los otros dos, como se ve en
la columna del núcleo. Es el patrón completo en una sola imagen: varias réplicas, en
máquinas distintas, tras una única dirección que reparte el tráfico.

---

## 3. Los cuatro sub-patrones

### Paso 6 — Service Discovery

```powershell
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl exec $p -- python -c "import socket; n='component-service.default.svc.cluster.local'; print(n, '->', socket.gethostbyname(n))"
```

![El nombre del servicio resuelve a su dirección estable](screenshots/06-service-discovery.png)

La consulta sale desde dentro de una réplica y el nombre del servicio resuelve a su
dirección estable. Las direcciones de las réplicas cambian cada vez que una muere o se
reubica; la del servicio no cambia nunca, así que ningún cliente necesita conocer la
dirección de ninguna réplica concreta.

### Paso 7 — Internal Load Balancing

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 200
```

![Reparto de 200 peticiones entre las cuatro réplicas y los tres nodos](screenshots/07-loadbalancing.png)

Las 200 peticiones se reparten entre las cuatro réplicas y los tres nodos, sin ningún fallo.
El reparto no es exactamente uniforme —57, 55, 47 y 41— porque el destino se elige al azar
en cada conexión y no por turnos. Con pocas peticiones es fácil no ver todas las réplicas y
concluir erróneamente que el reparto falla.

### Paso 8 — Replication

```powershell
# ventana 1
kubectl get pods -w
# ventana 2
kubectl delete pod ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
```

![El clúster crea el reemplazo de la réplica borrada](screenshots/08-replication.png)

Al borrar una réplica a mano, el clúster crea su reemplazo sin que nadie se lo pida y vuelve
a cuatro en unos 25 segundos. Replication no consiste en tener copias, sino en tener algo
que vigile su número de forma continua y cierre la diferencia entre lo declarado y lo real.

### Paso 9 — El registro de réplicas disponibles

```powershell
kubectl get endpointslices -l kubernetes.io/service-name=component-service -o "jsonpath={range .items[*].endpoints[*]}{.addresses[0]}{'  nodo='}{.nodeName}{'  ready='}{.conditions.ready}{'\n'}{end}"
```

![El registro del servicio con sus cuatro réplicas disponibles](screenshots/09-endpointslice.png)

El registro del servicio lista las cuatro réplicas, todas marcadas como disponibles. Es el
conjunto de destinos sobre el que se reparte el tráfico, y lo mantiene el propio clúster a
partir del selector del servicio: una réplica nace y entra sola, muere y sale sola.

---

## 4. Fallo de nodo

![El monitor de disponibilidad en marcha](screenshots/10a-monitor-en-marcha.png)

Un monitor lanza una petición por segundo y anota qué réplica y qué nodo la atendieron,
mientras en otra ventana se provoca el fallo. Responde a la única pregunta que importa en
fiabilidad: si el servicio dejó de responder en algún momento.

### Paso 10 — El balanceador y el estado publicado se contradicen

```powershell
kubectl get nodes
kubectl get pods -o wide
kubectl get endpointslices -l kubernetes.io/service-name=component-service -o "jsonpath={range .items[*].endpoints[*]}{.addresses[0]}{'  nodo='}{.nodeName}{'  ready='}{.conditions.ready}{'\n'}{end}"
```

![El nodo figura caído, sus réplicas aparecen en ejecución y el registro ya las excluye](screenshots/10-nodo-notready.jpeg)

Las tres salidas no concuerdan: el nodo figura como no disponible, sus dos réplicas siguen
informando que están en ejecución, y sin embargo el registro del servicio ya las ha marcado
como no disponibles. La segunda miente porque el agente que debía actualizar ese dato es
justamente el que desapareció con el nodo; el registro, en cambio, lo calcula el control del
clúster desde fuera. Y es el registro el que decide hacia dónde va el tráfico, de modo que
el servicio dejó de usar ese nodo varios minutos antes de que sus réplicas fueran retiradas.

### Paso 11 — Disponibilidad durante la desconexión del nodo

```bash
# ventana 1
bash scripts/availability-monitor.sh http://192.168.56.10:30080 480
# ventana 2
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.11 "sudo systemctl stop k3s-agent"
```

![335 de 336 peticiones correctas durante la caída del nodo](screenshots/11-disponibilidad-stop.png)

El servicio respondió 335 de 336 peticiones mientras un nodo entero estaba caído: 99.70 % de
disponibilidad. El primer y el último fallo son el mismo instante, así que no hubo ventana
degradada sino un hueco aislado de un segundo.

### Paso 12 — Disponibilidad durante la caída real de la máquina

```bash
# ventana 1
bash scripts/availability-monitor.sh http://192.168.56.10:30080 240
# ventana 2
VBoxManage controlvm machine-b poweroff
```

![Con la máquina apagada en frío la disponibilidad baja al 95.42 %](screenshots/12-disponibilidad-crash.png)

Con la máquina apagada en frío la disponibilidad baja al 95.42 %, con una ventana degradada
de 48 segundos entre el primer y el último fallo. La diferencia con el paso anterior es que
detener el agente no apaga los contenedores: simula que el nodo pierde contacto, no que la
máquina muere. En la caída real nadie avisa, y la comprobación de salud tampoco ayuda,
porque la ejecuta el agente del propio nodo y se apagó con él. La afirmación «el clúster
tolera la caída de un nodo sin pérdida de servicio» solo es cierta bajo un modo de fallo
concreto.

---

## 5. El tiempo de recuperación

### Paso 13 — La espera por defecto

```powershell
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl get pod $p -o "jsonpath={range .spec.tolerations[*]}{.key}{'  -> '}{.tolerationSeconds}{'s'}{'\n'}{end}"
```

![Cada réplica espera 300 segundos antes de ser reubicada](screenshots/13-tolerancia-default.png)

Cada réplica espera 300 segundos antes de ser reubicada si su nodo deja de responder, y
nadie escribió ese valor en el manifiesto: el clúster lo añade solo. Sumado a los ~45
segundos que tarda en detectarse la pérdida del nodo, la recuperación real ronda los seis
minutos, y no los cuarenta segundos que suele suponerse.

### Paso 14 — La espera ajustada

```powershell
kubectl patch deployment component-deployment --patch-file k8s/fast-failover-patch.yaml
Start-Sleep -Seconds 25
$p = ((kubectl get pods -o name | Select-Object -First 1) -replace '^pod/','')
kubectl get pod $p -o "jsonpath={range .spec.tolerations[*]}{.key}{'  -> '}{.tolerationSeconds}{'s'}{'\n'}{end}"
```

![Tras el ajuste, la espera baja a 20 segundos](screenshots/14-tolerancia-parcheada.png)

Tras aplicar el ajuste, esa misma espera baja a 20 segundos. El tiempo de recuperación es un
parámetro de diseño y no una constante del sistema; el compromiso es que acortarlo acelera
la recuperación pero aumenta el riesgo de reubicar réplicas sanas ante un corte de red
pasajero.

---

## 6. Extensión a la nube por VPN

### Paso 15 — El nodo remoto

```powershell
az vm list -g lab8-reliability -d -o table
```

![La máquina virtual remota en ejecución](screenshots/15-azure-vm.png)

La máquina virtual remota, en ejecución en la región `northcentralus`. Su tipo es ARM64,
arquitectura distinta de la de los dos nodos locales, y de ahí la necesidad de la imagen
multi-arquitectura del primer paso.

### Paso 16 — Los tres nodos en la VPN

```powershell
ssh -i $HOME\.ssh\lab8_ed25519 lab8@192.168.56.10 "tailscale status"
```

![Los tres nodos en la VPN, con conexión directa hacia el nodo remoto](screenshots/16-tailnet.png)

Los tres nodos aparecen en la VPN con sus direcciones privadas, y hacia el nodo remoto la
conexión es directa, sin intermediarios. Las tres máquinas se ven ahora como si estuvieran
en la misma red local, y es dentro de ese túnel por donde viaja el tráfico entre réplicas.

### Paso 17 — La red entre réplicas atraviesa la VPN

```bash
bash scripts/32-verify-pod-network.sh
```

![Conectividad y transferencias de 1 MB entre réplicas de nodos distintos](screenshots/17-red-de-pods.png)

Las seis combinaciones de ping entre réplicas de nodos distintos funcionan, y también las
seis transferencias de 1 MB. Esta segunda parte es la que importa: un fallo en el tamaño
máximo de paquete sería silencioso y parcial —las respuestas cortas pasan y las
transferencias grandes se cuelgan—, así que un ping no lo detectaría y el clúster parecería
sano sin estarlo.

### Paso 18 — El clúster híbrido balanceando

```powershell
kubectl get deployment component-deployment -o jsonpath='{.metadata.creationTimestamp}'
```

![La fecha de creación del despliegue, anterior a la migración](screenshots/18a-deployment-original.png)

```bash
bash scripts/loadtest.sh http://192.168.56.10:30080 200
```

![200 peticiones repartidas entre los tres nodos, incluido el remoto](screenshots/18-hibrido-balanceando.jpeg)

La fecha de creación del despliegue es anterior a la migración a la nube, lo que prueba que
es el mismo de la primera fase: el clúster se extendió sin reinstalarlo y sin perder su
estado. Y el reparto de 200 peticiones incluye al nodo remoto sin que se tocara una línea de
los manifiestos. Ese nodo responde unas 115 veces más lento que los locales y aun así recibe
una de cada tres peticiones, porque el reparto es aleatorio y ciego a la latencia: el patrón
Cluster da disponibilidad, no rendimiento.
