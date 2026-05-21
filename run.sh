#!/bin/bash
# ==============================================================
# run.sh - Build Docker image & open interactive shell
#
# Usage:
#   ./run.sh                    # Build + open bash shell
#   ./run.sh frontend           # Build + serve frontend with nginx
#   ./run.sh all                # Build + run nginx and backend in one container
#   ./run.sh script.py ...      # Build + run script directly
#
# Inside the container shell, you can run:
#   python3 backend/main.py
#   uvicorn backend.main:app --host 0.0.0.0 --port 8000 --reload
# ==============================================================

set -e

IMAGE_NAME="retrieval_baseline"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MODEL_CACHE_DIR="${MODEL_CACHE_DIR:-/AIClub_NAS/nghiadq/model_cache/retrievalBaseline}"

if [ "${MILVUS_HOST:-}" = "127.0.0.1" ] || [ "${MILVUS_HOST:-}" = "localhost" ]; then
    echo ">>> MILVUS_HOST=${MILVUS_HOST} points to the container itself; using 192.168.20.156 instead."
    MILVUS_HOST="192.168.20.156"
else
    MILVUS_HOST="${MILVUS_HOST:-192.168.20.156}"
fi

export MILVUS_HOST
export MILVUS_PORT="${MILVUS_PORT:-19530}"
export COLLECTION_NAME="${COLLECTION_NAME:-AIC25_fullbatch1}"
export CONFIG_FILE="${CONFIG_FILE:-/app/backend/config.json}"
export BACKEND_PORT="${BACKEND_PORT:-8000}"
export FRONTEND_PORT="${FRONTEND_PORT:-18299}"

mkdir -p "${MODEL_CACHE_DIR}"

# Build Docker image
echo ">>> Building Docker image '${IMAGE_NAME}'..."
docker build -t "${IMAGE_NAME}" "${SCRIPT_DIR}"

# Auto-select GPU with most free memory
SELECTED_GPU=""
GPU_NAME=""
if command -v nvidia-smi &> /dev/null; then
    SELECTED_GPU=$(nvidia-smi --query-gpu=index,memory.used --format=csv,noheader,nounits \
        | sort -t',' -k2 -n \
        | head -1 \
        | cut -d',' -f1 \
        | tr -d ' ')

    GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader -i "${SELECTED_GPU}" 2>/dev/null)
    GPU_MEM=$(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader -i "${SELECTED_GPU}" 2>/dev/null)
    echo ">>> Auto-selected GPU ${SELECTED_GPU}: ${GPU_NAME} (${GPU_MEM})"
fi

GPU_FLAG=""
if [ -n "${SELECTED_GPU}" ]; then
    GPU_FLAG="--gpus device=${SELECTED_GPU}"
fi

echo ">>> Build done!"
echo ">>> Using model cache: ${MODEL_CACHE_DIR}"
echo ">>> Milvus: ${MILVUS_HOST}:${MILVUS_PORT}, collection: ${COLLECTION_NAME}"
echo ">>> Backend config: ${CONFIG_FILE}"

if [ "$1" = "frontend" ] || [ "$1" = "nginx" ]; then
    BACKEND_UPSTREAM="${NGINX_BACKEND_UPSTREAM:-http://host.docker.internal:${BACKEND_PORT}}"
    echo ">>> Starting frontend nginx on host port ${FRONTEND_PORT}"
    echo ">>> Proxying /api and /ws to ${BACKEND_UPSTREAM}"
    docker run --rm -it \
        --add-host=host.docker.internal:host-gateway \
        -p "${FRONTEND_PORT}:80" \
        --shm-size=4g \
        -e BACKEND_UPSTREAM="${BACKEND_UPSTREAM}" \
        -v "${SCRIPT_DIR}:/app" \
        "${IMAGE_NAME}" \
        bash -lc 'rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf && sed "s|__BACKEND_UPSTREAM__|${BACKEND_UPSTREAM}|g" /app/docker/nginx/retrieval-baseline.conf > /etc/nginx/conf.d/retrieval-baseline.conf && nginx -t && exec nginx -g "daemon off;"'
    echo ">>> Done."
    exit 0
fi

if [ "$1" = "all" ]; then
    echo ">>> Starting backend on host port ${BACKEND_PORT} and frontend nginx on host port ${FRONTEND_PORT}"
    docker run --rm -it \
        ${GPU_FLAG} \
        -p "${BACKEND_PORT}:8000" \
        -p "${FRONTEND_PORT}:80" \
        --shm-size=4g \
        -e SELECTED_GPU="${SELECTED_GPU}" \
        -e GPU_NAME="${GPU_NAME}" \
        -e XDG_CACHE_HOME=/root/.cache \
        -e HF_HOME=/root/.cache/huggingface \
        -e HUGGINGFACE_HUB_CACHE=/root/.cache/huggingface/hub \
        -e TORCH_HOME=/root/.cache/torch \
        -e MILVUS_HOST="${MILVUS_HOST}" \
        -e MILVUS_PORT="${MILVUS_PORT}" \
        -e COLLECTION_NAME="${COLLECTION_NAME}" \
        -e CONFIG_FILE="${CONFIG_FILE}" \
        -e BACKEND_UPSTREAM="http://127.0.0.1:8000" \
        -v "${SCRIPT_DIR}:/app" \
        -v "${MODEL_CACHE_DIR}:/root/.cache" \
        "${IMAGE_NAME}" \
        bash -lc 'rm -f /etc/nginx/sites-enabled/default /etc/nginx/conf.d/default.conf && sed "s|__BACKEND_UPSTREAM__|${BACKEND_UPSTREAM}|g" /app/docker/nginx/retrieval-baseline.conf > /etc/nginx/conf.d/retrieval-baseline.conf && nginx -t && nginx && exec python3 /app/backend/main.py'
    echo ">>> Done."
    exit 0
fi

# If user passed arguments, run that command directly
if [ -n "$1" ]; then
    echo ">>> Running: python3 $@"
    docker run --rm -it \
        ${GPU_FLAG} \
        -p "${BACKEND_PORT}:8000" \
        --shm-size=4g \
        -e SELECTED_GPU="${SELECTED_GPU}" \
        -e GPU_NAME="${GPU_NAME}" \
        -e XDG_CACHE_HOME=/root/.cache \
        -e HF_HOME=/root/.cache/huggingface \
        -e HUGGINGFACE_HUB_CACHE=/root/.cache/huggingface/hub \
        -e TORCH_HOME=/root/.cache/torch \
        -e MILVUS_HOST="${MILVUS_HOST}" \
        -e MILVUS_PORT="${MILVUS_PORT}" \
        -e COLLECTION_NAME="${COLLECTION_NAME}" \
        -e CONFIG_FILE="${CONFIG_FILE}" \
        -v "${SCRIPT_DIR}:/app" \
        -v "${MODEL_CACHE_DIR}:/root/.cache" \
        "${IMAGE_NAME}" \
        python3 "$@"
else
    # No arguments: open interactive bash shell
    echo ">>> Opening interactive shell. Run your commands inside:"
    echo ">>>   python3 backend/main.py"
    echo ">>>   uvicorn backend.main:app --host 0.0.0.0 --port 8000 --reload"
    echo ">>>   exit  (to quit)"
    docker run --rm -it \
        ${GPU_FLAG} \
        -p "${BACKEND_PORT}:8000" \
        -p "${FRONTEND_PORT}:80" \
        --shm-size=4g \
        -e SELECTED_GPU="${SELECTED_GPU}" \
        -e GPU_NAME="${GPU_NAME}" \
        -e XDG_CACHE_HOME=/root/.cache \
        -e HF_HOME=/root/.cache/huggingface \
        -e HUGGINGFACE_HUB_CACHE=/root/.cache/huggingface/hub \
        -e TORCH_HOME=/root/.cache/torch \
        -e MILVUS_HOST="${MILVUS_HOST}" \
        -e MILVUS_PORT="${MILVUS_PORT}" \
        -e COLLECTION_NAME="${COLLECTION_NAME}" \
        -e CONFIG_FILE="${CONFIG_FILE}" \
        -v "${SCRIPT_DIR}:/app" \
        -v "${MODEL_CACHE_DIR}:/root/.cache" \
        "${IMAGE_NAME}" \
        /bin/bash
fi

echo ">>> Done."
