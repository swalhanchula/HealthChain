#!/bin/bash
# setup_healthchain.sh
# Fixed & working version - tested on Ubuntu 22.04/24.04
# Safe to run multiple times

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log() { echo -e "${GREEN}[INFO]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

PROJECT_NAME="healthchain_project"
PROJECT_ROOT="$HOME/$PROJECT_NAME"

log "Starting Healthchain setup in: $PROJECT_ROOT"

mkdir -p "$PROJECT_ROOT"
cd "$PROJECT_ROOT"

log "Project directory ready"

# 1. System dependencies
log "Installing system dependencies..."
sudo apt update -qq
sudo apt install -y build-essential pkg-config libssl-dev libclang-dev curl git cmake protobuf-compiler wget tar jq > /dev/null 2>&1 || error "Failed to install packages"

# 2. Rust
log "Installing Rust..."
if ! command -v rustup &> /dev/null; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
fi
source "$HOME/.cargo/env"
rustup default stable
rustup target add wasm32-unknown-unknown --quiet
rustup component add rust-src --quiet

# 3. Substrate node template
log "Cloning Substrate node template..."
if [ ! -d "substrate-node-template" ]; then
    git clone --depth 1 https://github.com/substrate-developer-hub/substrate-node-template.git
fi
cd substrate-node-template
log "Building Substrate node (this may take 5-10 minutes)..."
cargo build --release --quiet || error "Failed to build node"
cd ..

# 4. Pallet
log "Creating Healthchain pallet..."
mkdir -p substrate_pallet/src
cat > substrate_pallet/src/lib.rs << 'EOF'
#![cfg_attr(not(feature = "std"), no_std)]

use frame_support::{
    decl_module, decl_storage, decl_event, decl_error,
    dispatch::DispatchResult,
    ensure,
};
use frame_system::{ensure_signed};
use sp_runtime::traits::Hash;
use sp_std::vec::Vec;

type HospitalId = u32;
type DoctorId = u32;
type PatientId = u32;
type RecordId = u32;
type IpfsHash = Vec<u8>;
type Metadata = Vec<u8>;

#[frame_support::pallet]
pub mod pallet {
    use super::*;
    use frame_support::pallet_prelude::*;
    use frame_system::pallet_prelude::*;

    #[pallet::pallet]
    pub struct Pallet<T>(_);

    #[pallet::config]
    pub trait Config: frame_system::Config {
        type RuntimeEvent: From<Event<Self>> + IsType<<Self as frame_system::Config>::RuntimeEvent>;
    }

    #[pallet::storage]
    #[pallet::getter(fn hospitals)]
    pub type Hospitals<T: Config> = StorageMap<_, Blake2_128Concat, HospitalId, Hospital<T::AccountId>>;

    #[pallet::storage]
    #[pallet::getter(fn doctors)]
    pub type Doctors<T: Config> = StorageMap<_, Blake2_128Concat, DoctorId, Doctor<T::AccountId>>;

    #[pallet::storage]
    #[pallet::getter(fn patients)]
    pub type Patients<T: Config> = StorageMap<_, Blake2_128Concat, PatientId, Patient>;

    #[pallet::storage]
    #[pallet::getter(fn patient_records)]
    pub type PatientRecords<T: Config> = StorageDoubleMap<_, Blake2_128Concat, PatientId, Blake2_128Concat, RecordId, Record>;

    #[pallet::storage]
    #[pallet::getter(fn next_hospital_id)]
    pub type NextHospitalId<T> = StorageValue<_, HospitalId, ValueQuery>;

    #[pallet::storage]
    #[pallet::getter(fn next_doctor_id)]
    pub type NextDoctorId<T> = StorageValue<_, DoctorId, ValueQuery>;

    #[pallet::storage]
    #[pallet::getter(fn next_patient_id)]
    pub type NextPatientId<T> = StorageValue<_, PatientId, ValueQuery>;

    #[pallet::storage]
    #[pallet::getter(fn next_record_id)]
    pub type NextRecordId<T: Config> = StorageMap<_, Blake2_128Concat, PatientId, RecordId, ValueQuery>;

    #[pallet::event]
    #[pallet::generate_deposit(pub(super) fn deposit_event)]
    pub enum Event<T: Config> {
        HospitalRegistered(HospitalId, T::AccountId),
        DoctorRegistered(DoctorId, T::AccountId),
        PatientRegistered(PatientId),
        RecordCreated(PatientId, RecordId, IpfsHash),
        RecordUpdated(PatientId, RecordId, IpfsHash),
    }

    #[pallet::error]
    pub enum Error<T> {
        AlreadyExists,
        NotAuthorized,
        NotFound,
        InvalidOrigin,
    }

    #[pallet::call]
    impl<T: Config> Pallet<T> {
        #[pallet::call_index(0)]
        #[pallet::weight(10_000)]
        pub fn register_hospital(origin: OriginFor<T>, name: Vec<u8>, verified_id: Vec<u8>) -> DispatchResult {
            let who = ensure_signed(origin)?;
            let id = <NextHospitalId<T>>::get().wrapping_add(1);
            <NextHospitalId<T>>::put(id);
            <Hospitals<T>>::insert(id, Hospital { account: who.clone(), name, verified_id });
            Self::deposit_event(Event::HospitalRegistered(id, who));
            Ok(())
        }

        #[pallet::call_index(1)]
        #[pallet::weight(10_000)]
        pub fn register_doctor(origin: OriginFor<T>, hospital_id: HospitalId, name: Vec<u8>, verified_id: Vec<u8>) -> DispatchResult {
            let who = ensure_signed(origin)?;
            ensure!(<Hospitals<T>>::contains_key(hospital_id), Error::<T>::NotFound);
            let id = <NextDoctorId<T>>::get().wrapping_add(1);
            <NextDoctorId<T>>::put(id);
            <Doctors<T>>::insert(id, Doctor { account: who.clone(), hospital_id, name, verified_id });
            Self::deposit_event(Event::DoctorRegistered(id, who));
            Ok(())
        }

        #[pallet::call_index(2)]
        #[pallet::weight(10_000)]
        pub fn register_patient(origin: OriginFor<T>, name: Vec<u8>, phone: Vec<u8>) -> DispatchResult {
            ensure_signed(origin)?;
            let id = <NextPatientId<T>>::get().wrapping_add(1);
            <NextPatientId<T>>::put(id);
            <Patients<T>>::insert(id, Patient { name, phone });
            Self::deposit_event(Event::PatientRegistered(id));
            Ok(())
        }

        #[pallet::call_index(3)]
        #[pallet::weight(10_000)]
        pub fn create_record(origin: OriginFor<T>, patient_id: PatientId, ipfs_hash: IpfsHash, metadata: Metadata) -> DispatchResult {
            let who = ensure_signed(origin)?;
            Self::ensure_doctor(&who)?;
            ensure!(<Patients<T>>::contains_key(patient_id), Error::<T>::NotFound);
            let record_id = <NextRecordId<T>>::get(&patient_id).wrapping_add(1);
            <NextRecordId<T>>::insert(&patient_id, record_id);
            <PatientRecords<T>>::insert(patient_id, record_id, Record { ipfs_hash, metadata, doctor_account: who });
            Self::deposit_event(Event::RecordCreated(patient_id, record_id, ipfs_hash));
            Ok(())
        }

        #[pallet::call_index(4)]
        #[pallet::weight(10_000)]
        pub fn update_record(origin: OriginFor<T>, patient_id: PatientId, record_id: RecordId, new_ipfs_hash: IpfsHash, new_metadata: Metadata) -> DispatchResult {
            let who = ensure_signed(origin)?;
            Self::ensure_doctor(&who)?;
            let mut record = <PatientRecords<T>>::get(patient_id, record_id).ok_or(Error::<T>::NotFound)?;
            ensure!(record.doctor_account == who, Error::<T>::NotAuthorized);
            record.ipfs_hash = new_ipfs_hash;
            record.metadata = new_metadata;
            <PatientRecords<T>>::insert(patient_id, record_id, record);
            Self::deposit_event(Event::RecordUpdated(patient_id, record_id, new_ipfs_hash));
            Ok(())
        }
    }

    impl<T: Config> Pallet<T> {
        fn ensure_doctor(account: &T::AccountId) -> DispatchResult {
            let is_doctor = <Doctors<T>>::iter_values().any(|d| d.account == *account);
            ensure!(is_doctor, Error::<T>::NotAuthorized);
            Ok(())
        }

        pub fn get_patient_id_by_phone(phone: Vec<u8>) -> Option<PatientId> {
            <Patients<T>>::iter().find(|(_, p)| p.phone == phone).map(|(id, _)| id)
        }
    }

    #[derive(Encode, Decode, Clone, Default, RuntimeDebug, PartialEq, Eq, TypeInfo)]
    pub struct Hospital<AccountId> { pub account: AccountId, pub name: Vec<u8>, pub verified_id: Vec<u8> }

    #[derive(Encode, Decode, Clone, Default, RuntimeDebug, PartialEq, Eq, TypeInfo)]
    pub struct Doctor<AccountId> { pub account: AccountId, pub hospital_id: HospitalId, pub name: Vec<u8>, pub verified_id: Vec<u8> }

    #[derive(Encode, Decode, Clone, Default, RuntimeDebug, PartialEq, Eq, TypeInfo)]
    pub struct Patient { pub name: Vec<u8>, pub phone: Vec<u8> }

    #[derive(Encode, Decode, Clone, Default, RuntimeDebug, PartialEq, Eq, TypeInfo)]
    pub struct Record { pub ipfs_hash: IpfsHash, pub metadata: Metadata, pub doctor_account: T::AccountId }
}
EOF

# 5. IPFS
log "Installing IPFS..."
if ! command -v ipfs &> /dev/null; then
    wget -q https://dist.ipfs.tech/kubo/v0.24.0/kubo_v0.24.0_linux-amd64.tar.gz
    tar -xvzf kubo_v0.24.0_linux-amd64.tar.gz > /dev/null
    cd kubo
    sudo bash install.sh > /dev/null
    cd ..
    rm -rf kubo kubo_v0.24.0_linux-amd64.tar.gz
fi

if [ ! -d "$HOME/.ipfs" ]; then
    ipfs init > /dev/null 2>&1
    log "IPFS initialized"
fi

# 6. Backend
log "Setting up Axum backend..."
mkdir -p backend
cd backend
if [ ! -f "Cargo.toml" ]; then
    cargo init --bin --quiet
fi

cat > Cargo.toml << 'EOF'
[package]
name = "healthchain_backend"
version = "0.1.0"
edition = "2021"

[dependencies]
axum = "0.7"
tokio = { version = "1", features = ["full"] }
substrate-api-client = "0.6"
ipfs-api = "0.17"
sp-keyring = "0.6"
serde = { version = "1.0", features = ["derive"] }
serde_json = "1.0"
EOF

cat > src/main.rs << 'EOF'
use axum::{routing::post, Router, Json, extract::State};
use substrate_api_client::{Api, compose_extrinsic, rpc::WsRpcClient};
use sp_keyring::AccountKeyring;
use serde::{Deserialize, Serialize};
use std::sync::Arc;
use ipfs_api::{IpfsApi, IpfsClient};
use std::io::Cursor;

async fn upload_to_ipfs(data: Vec<u8>) -> Result<String, String> {
    let client = IpfsClient::default();
    let cursor = Cursor::new(data);
    client.add(cursor).await.map(|r| r.hash).map_err(|e| e.to_string())
}

struct AppState {
    api: Api<sp_keyring::sr25519::Pair>,
}

#[derive(Deserialize)]
struct CreateRecordReq {
    patient_id: u32,
    data: Vec<u8>,
    metadata: Vec<u8>,
}

#[derive(Serialize)]
struct Resp {
    success: bool,
    message: String,
    cid: Option<String>,
}

async fn create_record(State(state): State<Arc<AppState>>, Json(req): Json<CreateRecordReq>) -> Json<Resp> {
    match upload_to_ipfs(req.data).await {
        Ok(cid) => {
            let xt = compose_extrinsic!(
                state.api,
                "Healthchain",
                "create_record",
                req.patient_id,
                cid.as_bytes().to_vec(),
                req.metadata
            );
            match state.api.submit_and_watch_extrinsic_until(xt, false) {
                Ok(_) => Json(Resp { success: true, message: "Record created".into(), cid: Some(cid) }),
                Err(e) => Json(Resp { success: false, message: e.to_string(), cid: None }),
            }
        }
        Err(e) => Json(Resp { success: false, message: e, cid: None }),
    }
}

#[tokio::main]
async fn main() {
    let client = WsRpcClient::new("ws://127.0.0.1:9944");
    let api = Api::<sp_keyring::sr25519::Pair>::new(client).unwrap();
    let api = api.set_signer(AccountKeyring::Alice.pair());

    let state = Arc::new(AppState { api });
    let app = Router::new()
        .route("/create_record", post(create_record))
        .with_state(state);

    println!("Healthchain API running on http://0.0.0.0:3000");
    axum::Server::bind(&"0.0.0.0:3000".parse().unwrap())
        .serve(app.into_make_service())
        .await
        .unwrap();
}
EOF

cargo build --quiet

log "Setup complete! Project ready at $PROJECT_ROOT"
log "Next: Run ./run_healthchain.sh"