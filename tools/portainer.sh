#!/bin/bash
# Deploy or update a compose stack in Portainer so it stays editable in the Portainer web UI (pi5system).
# Usage: portainer.sh deploy NAME FILE  |  portainer.sh list
set -u
DIR=$(dirname "$(dirname "$(readlink -f "$0")")")
# shellcheck source=/dev/null
source "$DIR/secrets/passwords.env"
P=http://127.0.0.1:9000
TOK=$(curl -fs -X POST $P/api/auth -H 'Content-Type: application/json' \
  -d "$(jq -n --arg p "$PORTAINER_PASS" '{username:"admin",password:$p}')" | jq -r .jwt)
[[ -n $TOK && $TOK != null ]] || { echo "Could not log in to Portainer"; exit 1; }
EP=$(curl -fs -H "Authorization: Bearer $TOK" $P/api/endpoints | jq -r '.[0].Id')
case ${1:-} in
  deploy)
    NAME=$2; FILE=$3
    ID=$(curl -fs -H "Authorization: Bearer $TOK" $P/api/stacks | jq -r --arg n "$NAME" '.[] | select(.Name==$n) | .Id')
    if [[ -n $ID ]]; then
      BODY=$(jq -n --rawfile f "$FILE" '{stackFileContent:$f, env:[], prune:true, pullImage:false}')
      curl -s -X PUT -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' "$P/api/stacks/$ID?endpointId=$EP" -d "$BODY" | jq -c '{Id,Name,Status,message}'
    else
      BODY=$(jq -n --arg n "$NAME" --rawfile f "$FILE" '{name:$n, stackFileContent:$f, env:[]}')
      curl -s -X POST -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' "$P/api/stacks/create/standalone/string?endpointId=$EP" -d "$BODY" | jq -c '{Id,Name,Status,message}'
    fi ;;
  list) curl -fs -H "Authorization: Bearer $TOK" $P/api/stacks | jq -c '.[] | {Id,Name,Status}' ;;
  *) echo "usage: portainer.sh deploy NAME FILE | list" ;;
esac
