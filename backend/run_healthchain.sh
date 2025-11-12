#!/bin/bash
# run_healthchain.sh
# Starts IPFS, Substrate node, and backend API

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[RUN]${NC} $1"; }

PROJECT_ROOT="$HOME/healthchain_project"
cd "$PROJECT_ROOT"

log "Starting IPFS daemon..."
ipfs daemon > /dev/null 2>&1 &
sleep 5

log "Starting Substrate node (dev mode)..."
cd substrate-node-template
./target/release/node-template --dev --tmp --ws-port 9944 > node.log 2>&1 &
NODE_PID=$!
echo $NODE_PID > node.pid
cd ..

sleep 8
log "Substrate node running (PID: $NODE_PID)"

log "Starting Axum backend API..."
cd backend
cargo run > backend.log 2>&1 &
BACKEND_PID=$!
echo $BACKEND_PID > backend.pid
cd ..

log "Healthchain is LIVE!"
echo
echo "   API:        http://localhost:3000"
echo "   Substrate:  ws://localhost:9944"
echo "   IPFS:       http://localhost:5001"
echo "   Logs:       ~/healthchain_project/substrate-node-template/node.log"
echo "   Stop:       pkill -f node-template && pkill -f cargo && ipfs shutdown"
echo
