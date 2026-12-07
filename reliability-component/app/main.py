"""
Reliability Component — Laboratory 8 (Software Architecture, UNAL 2026-II)

Componente de referencia del laboratorio. Expone un endpoint HTTP que devuelve
su propio hostname, lo que permite observar directamente Replication e Internal
Load Balancing: cada replica corre en un pod distinto, asi que respuestas
sucesivas a traves del Service muestran hostnames distintos.

Extension sobre el enunciado (§4.1): se anade tambien el nodo que atendio la
peticion (via downward API) y un endpoint /healthz para las probes de
Kubernetes. El campo "node" es lo que permite evidenciar que el nodo remoto en
la nube entra realmente al pool de balanceo.
"""

import os
import socket

from fastapi import FastAPI

app = FastAPI(title="Reliability Component", version="1.0.0")


@app.get("/")
def read_root():
    return {
        "message": "Hello from the cluster!",
        "host": socket.gethostname(),
        "node": os.getenv("NODE_NAME", "unknown"),
    }


@app.get("/healthz")
def healthz():
    """Usado por readinessProbe y livenessProbe."""
    return {"status": "ok"}
