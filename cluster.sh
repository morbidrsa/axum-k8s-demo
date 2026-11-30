#!/usr/bin/env bash
set -euo pipefail

CLUSTER_NAME="k8s-dev"
LOCAL_PORT=8080
PID_FILE="/tmp/axum-port-forward.pid"

up() {
  echo "[INFO] Starting container system and Kubernetes cluster ($CLUSTER_NAME)..."
  container system start
  if ! container cluster list 2>/dev/null | grep -q "$CLUSTER_NAME"; then
    container cluster create --name "$CLUSTER_NAME" --shared-image-store
  fi

  echo "[INFO] Building container images..."
  container build -t axum-backend:latest ./backend
  container build -t axum-frontend:latest ./frontend

  echo "[INFO] Deploying MariaDB..."
  kubectl apply -f k8s/mariadb.yaml
  kubectl wait --for=condition=ready pod -l app=mariadb --timeout=60s

  echo "[INFO] Deploying Backend & Frontend..."
  kubectl apply -f k8s/backend.yaml
  kubectl apply -f k8s/frontend.yaml
  kubectl wait --for=condition=ready pod -l app=axum-backend --timeout=60s
  kubectl wait --for=condition=ready pod -l app=frontend --timeout=60s

  start_forward
  echo "[DONE] Stack is live at http://localhost:$LOCAL_PORT"
}

rebuild() {
  local tag
  tag="dev-$(date +%s)"

  echo "[INFO] Rebuilding images with tag :$tag..."
  container build -t "axum-backend:$tag" ./backend
  container build -t "axum-frontend:$tag" ./frontend

  echo "[INFO] Updating deployments..."
  kubectl set image deployment/axum-backend "axum-backend=axum-backend:$tag"
  kubectl set image deployment/frontend "frontend=axum-frontend:$tag"

  echo "[INFO] Waiting for rollout to complete..."
  kubectl rollout status deployment/axum-backend --timeout=60s
  kubectl rollout status deployment/frontend --timeout=60s

  start_forward
  echo "[DONE] Rebuilt and deployed :$tag at http://localhost:$LOCAL_PORT"
}

status() {
  echo "=== Cluster ==="
  container cluster list 2>/dev/null || echo "Cluster daemon not running."

  echo ""
  echo "=== Pods ==="
  kubectl get pods -o wide 2>/dev/null || echo "Cluster unreachable."

  echo ""
  echo "=== Services ==="
  kubectl get services 2>/dev/null || true

  echo ""
  echo "=== Port Forward ==="
  if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "Running (PID $(cat "$PID_FILE")) -> http://localhost:$LOCAL_PORT"
  else
    echo "Stopped"
  fi
}

down() {
  echo "[INFO] Stopping background port-forward..."
  stop_forward

  echo "[INFO] Deleting Kubernetes cluster ($CLUSTER_NAME)..."
  container cluster delete --name "$CLUSTER_NAME" || true

  echo "[INFO] Stopping container daemon..."
  container system stop || true

  echo "[DONE] Everything shut down cleanly."
}

start_forward() {
  echo "[INFO] Starting background port-forward on http://localhost:$LOCAL_PORT..."
  stop_forward
  nohup sh -c "while true; do kubectl port-forward service/frontend-service ${LOCAL_PORT}:80 >/dev/null 2>&1; sleep 2; done" >/dev/null 2>&1 &
  echo $! > "$PID_FILE"
}

stop_forward() {
  if [[ -f "$PID_FILE" ]]; then
    kill "$(cat "$PID_FILE")" 2>/dev/null || true
    rm -f "$PID_FILE"
  fi
  pkill -f "kubectl port-forward service/frontend-service" 2>/dev/null || true
}

case "${1:-}" in
  up)      up ;;
  rebuild) rebuild ;;
  status)  status ;;
  down)    down ;;
  *)
    echo "Usage: ./cluster.sh {up|rebuild|status|down}"
    exit 1
    ;;
esac

