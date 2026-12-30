#!/usr/bin/env bash
# Initial setup of the Buena Vista workspace.
#
# The empty start ("Foundry turns your data into an ontology") is the
# workspace with no ontology. This script is safe to run again:
# lattice joins return the same membership, and the ontology's client
# token returns the ontology a previous run made.
#
# Requires the lab API and the lattice engine. FOUNDRY_LOCAL_TOKEN is
# the install token from the devenv shell. It is never printed.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
api=${FOUNDRY_API_URL:-http://127.0.0.1:8082}
engine=${FOUNDRY_ENGINE_ADDR:-127.0.0.1:51051}
oip_target=${FOUNDRY_ENGINE_TARGET:-127.0.0.1:51051}
token=${FOUNDRY_LOCAL_TOKEN:?set FOUNDRY_LOCAL_TOKEN to the install token}
project_slug=buena-vista
project_name="Buena Vista"
database_slug=buena-vista
database_name="Buena Vista"
ontology_name="Buena Vista"
client_token=vista-setup-buena-vista

if ! command -v jq >/dev/null || ! command -v grpcurl >/dev/null; then
  echo "setup-vista: jq and grpcurl are required" >&2
  exit 1
fi

auth=(-H "Authorization: Bearer ${token}" -H "Content-Type: application/json")

api_get() {
  curl -fsS "${auth[@]}" "$api$1"
}

api_post() {
  curl -fsS "${auth[@]}" -d "$2" "$api$1"
}

step() {
  printf 'setup-vista: %s\n' "$1"
}

step "read the Buena Vista workspace"
workspace_id=$(api_get /v1/workspaces | jq -er '.workspaces[] | select(.slug=="vista") | .id')
step "workspace vista is ${workspace_id}"

join() {
  local project=$1
  step "join ${project} to vista"
  grpcurl -plaintext -H "x-signals-project: ${project}" -d '{}' \
    "$engine" zndx.foundry.v1.Foundry/JoinWorkspace >/dev/null
}

join signals-hardware
join signals

step "members of vista"
grpcurl -plaintext "$engine" zndx.foundry.v1.Foundry/ListMembers

step "ensure the Helix project ${project_slug}"
projects=$(api_get "/v1/projects?workspaceId=${workspace_id}")
project_id=$(jq -r --arg slug "$project_slug" '.projects // [] | map(select(.slug==$slug)) | .[0].id // empty' <<<"$projects")
if [[ -z $project_id ]]; then
  project_id=$(api_post /v1/projects "$(jq -nc \
    --arg ws "$workspace_id" --arg slug "$project_slug" --arg name "$project_name" \
    '{workspaceId:$ws, slug:$slug, displayName:$name}')" | jq -er '.id')
  step "created project ${project_id}"
else
  step "project already exists ${project_id}"
fi

step "ensure the Helix database ${database_slug}"
tenants=$(api_get "/v1/tenants?projectId=${project_id}")
tenant_id=$(jq -r --arg slug "$database_slug" '.tenants // [] | map(select(.slug==$slug and (.deletedAt|not))) | .[0].id // empty' <<<"$tenants")
if [[ -z $tenant_id ]]; then
  tenant_id=$(api_post /v1/tenants "$(jq -nc \
    --arg project "$project_id" --arg slug "$database_slug" --arg name "$database_name" \
    '{projectId:$project, slug:$slug, name:$name}')" | jq -er '.tenant.id')
  step "created database ${tenant_id}"
else
  step "database already exists ${tenant_id}"
fi

step "ensure the ontology ${ontology_name}"
ontology_id=$(api_post "/v1/workspaces/${workspace_id}/foundry/ontologies" "$(jq -nc \
  --arg name "$ontology_name" --arg tenant "$tenant_id" --arg token "$client_token" \
  '{name:$name, tenantId:$tenant, clientToken:$token}')" | jq -er '.ontology.id')
step "ontology ${ontology_id} on database ${tenant_id}"

count=$(api_get "/v1/workspaces/${workspace_id}/foundry/ontologies" | jq -er '.ontologies | length')
step "the workspace holds ${count} ontology"
if [[ $count -lt 1 ]]; then
  echo "setup-vista: the workspace still has no ontology" >&2
  exit 1
fi
step "connect Foundry to the local lattice engine over OIP"
live=$(grpcurl -plaintext "$engine" inference.GRPCInferenceService/ServerLive)
if ! jq -e '.live == true' >/dev/null <<<"$live"; then
  echo "setup-vista: OIP is not live at ${engine}" >&2
  exit 1
fi
ready=$(grpcurl -plaintext -d '{"name":"thinking"}' "$engine" inference.GRPCInferenceService/ModelReady | jq -r '.ready // false')
step "OIP ServerLive at ${engine}; ModelReady thinking=${ready}"
if [[ -n ${FOUNDRY_ENGINE_TARGET_FILE:-} ]]; then
  target_file=$FOUNDRY_ENGINE_TARGET_FILE
elif [[ -n ${DEVENV_STATE:-} ]]; then
  target_file=$DEVENV_STATE/engine-target
else
  api_port=${api##*:}
  api_port=${api_port%%/*}
  api_pid=$(ss -ltnp | awk -v p=":${api_port}" '$0 ~ p {if (match($0,/pid=([0-9]+)/,m)) {print m[1]; exit}}')
  if [[ -z ${api_pid:-} ]]; then
    echo "setup-vista: the API is not listening on ${api_port}, so the OIP target file has nowhere to go" >&2
    exit 1
  fi
  api_exe=$(readlink -f "/proc/${api_pid}/exe")
  target_file=$(dirname "$(dirname "$api_exe")")/engine-target
fi
mkdir -p "$(dirname "$target_file")"
printf '%s\n' "$oip_target" >"$target_file"
step "wrote ${target_file} (${oip_target})"
ai=$(api_get "/v1/workspaces/${workspace_id}/foundry/ai")
label=$(jq -r '.ai.default.label // empty' <<<"$ai")
if [[ $label == "Lattice engine" ]]; then
  step "the API reports the lattice engine (capability thinking)"
else
  step "the API will report the lattice engine after it next starts"
fi
step "done. Open ${FOUNDRY_ORIGIN:-http://tinybox.dev.vista.zndx.org:3000}/ontology"
