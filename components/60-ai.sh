# shellcheck shell=bash
comp_register ai "Pi AI" "Your own ChatGPT-style chat site and OpenAI-compatible API (Open WebUI + Ollama, port 3000)" on "docker"

# Writes the AI stack. The Hailo service block is kept only when the AI Hat part is installed.
ai_render() {
  local f=$PI5_DIR/stacks/ai.yml
  if is_installed hailo || [[ " ${INSTALLING:-} " == *" hailo "* ]]; then
    export PI5_OLLAMA_URLS="http://ollama:11434;http://hailo-ollama:8000"
    render "$REPO_DIR/files/stacks/ai.yml" "$f" 600 "$PI5_UID:$PI5_GID"
    sed -i '/^# >>> hailo$/d; /^# <<< hailo$/d' "$f"
  else
    export PI5_OLLAMA_URLS="http://ollama:11434"
    render "$REPO_DIR/files/stacks/ai.yml" "$f" 600 "$PI5_UID:$PI5_GID"
    sed -i '/^# >>> hailo$/,/^# <<< hailo$/d' "$f"
  fi
}

ai_webui_token() {
  curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/signin -H 'Content-Type: application/json' \
    -d "$(jq -n --arg e "$PI5_USER@$PI5_HOSTNAME.local" --arg p "$WEBUI_PASS" '{email:$e,password:$p}')" | jq -r '.token // empty'
}

# Small models can't handle Open WebUI's built-in tools (a long tool list goes with every chat):
# the Hailo server rejects the request and CPU models overflow their context. Turn them off for
# every model, and skip the slow "thinking" step on the CPU model.
ai_tune() {
  local tok=$1 api=http://127.0.0.1:3000/api/v1 cfg body
  cfg=$(curl -fs "$api/configs/models" -H "Authorization: Bearer $tok") || { warn "Couldn't read the chat site's model settings"; return 1; }
  curl -fs -X POST "$api/configs/models" -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
    -d "$(jq -c '.DEFAULT_MODEL_METADATA=((.DEFAULT_MODEL_METADATA // {}) * {capabilities:{builtin_tools:false}})' <<<"$cfg")" >/dev/null \
    || { warn "Couldn't update the chat site's model settings"; return 1; }
  body=$(jq -n --arg m "$PI5_AI_MODEL" '{id:$m,base_model_id:null,name:$m,meta:{capabilities:{builtin_tools:false}},params:{think:false},is_active:true}')
  curl -fs -X POST "$api/models/create" -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' -d "$body" >/dev/null 2>&1 ||
    curl -fs -X POST "$api/models/model/update" -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' -d "$body" >/dev/null 2>&1
  ok "Models set up for small-model chat (built-in tools off, quick answers on $PI5_AI_MODEL)"
}

ai_install() {
  install -d -o "$PI5_UID" -g "$PI5_GID" "$PI5_DIR/data/ollama" "$PI5_DIR/data/open-webui"
  ai_render
  local f=$PI5_DIR/stacks/ai.yml tok cfg key
  pull_images "$f" || return 1
  stack_deploy ai "$f" || return 1
  info "waiting for the chat site (the first start downloads a helper model and can take ~10 minutes)"
  wait_http http://127.0.0.1:3000/health 1200 || { warn "Open WebUI did not come up: docker logs open-webui"; return 1; }

  # Create the admin account ourselves, so nobody on the network can grab it first.
  if [[ $(curl -fs http://127.0.0.1:3000/api/config | jq -r '.onboarding // false') == true ]]; then
    curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/signup -H 'Content-Type: application/json' \
      -d "$(jq -n --arg n "$PI5_USER" --arg e "$PI5_USER@$PI5_HOSTNAME.local" --arg p "$WEBUI_PASS" '{name:$n,email:$e,password:$p}')" >/dev/null \
      && ok "Chat site admin account created"
  fi
  tok=$(ai_webui_token)
  if [[ -n $tok ]]; then
    cfg=$(curl -fs http://127.0.0.1:3000/api/v1/auths/admin/config -H "Authorization: Bearer $tok") &&
    curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/admin/config -H "Authorization: Bearer $tok" -H 'Content-Type: application/json' \
      -d "$(jq '.ENABLE_SIGNUP=false | .ENABLE_API_KEYS=true | .ENABLE_COMMUNITY_SHARING=false' <<<"$cfg")" >/dev/null &&
      ok "Sign-ups off, API keys on"
    if [[ ! -s $PI5_DIR/secrets/webui_api_key ]]; then
      key=$(curl -fs -X POST http://127.0.0.1:3000/api/v1/auths/api_key -H "Authorization: Bearer $tok" | jq -r '.api_key // empty')
      [[ -n $key ]] && { install -m 600 -o "$PI5_UID" -g "$PI5_GID" /dev/null "$PI5_DIR/secrets/webui_api_key"; echo "$key" >"$PI5_DIR/secrets/webui_api_key"; ok "API key saved"; }
    fi
  else
    warn "Could not sign in to the chat site as $PI5_USER@$PI5_HOSTNAME.local (was the admin made by hand?)"
  fi

  if ! curl -fs http://127.0.0.1:11434/api/tags | jq -e --arg m "$PI5_AI_MODEL" '.models[] | select(.name==$m)' >/dev/null; then
    if ask "Download the CPU model $PI5_AI_MODEL now (about 2.7 GB)?" y; then
      info "downloading $PI5_AI_MODEL (on slow internet this takes a while)"
      curl -fs -m 7200 http://127.0.0.1:11434/api/pull -d "$(jq -n --arg m "$PI5_AI_MODEL" '{model:$m,stream:false}')" | grep -q success \
        && ok "$PI5_AI_MODEL ready" || warn "Model download failed; get it later in the chat site (Settings > Models)"
    fi
  fi
  [[ -n ${tok:-} ]] && ai_tune "$tok"
  ok "Pi AI: http://$PI5_HOSTNAME:3000  (email $PI5_USER@$PI5_HOSTNAME.local, password WEBUI_PASS)"
}

ai_uninstall() {
  stack_remove ai "$PI5_DIR/stacks/ai.yml"
  ok "AI apps removed (models and chats stay in $PI5_DIR/data; delete that folder to free the space)"
}

ai_status() {
  local s; s=$(container_state open-webui)
  if [[ $s == running ]]; then
    echo "running|$(curl -fs -m 3 http://127.0.0.1:11434/api/tags | jq -r '[.models[].name] | join(", ")' 2>/dev/null)"
  else echo "$s|"; fi
}
