#!/bin/bash

##############################################################################
# Script di installazione Oxidized per Ubuntu Server 24.04
# Versione: 2.0
# Descrizione: Installazione guidata e automatizzata di Oxidized
# Autore: Generato per ambiente aziendale VMware vSphere
##############################################################################

set -euo pipefail  # Strict mode

# Colori per output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Variabili globali
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/log/oxidized-installer.log"
OXIDIZED_USER="oxidized"
OXIDIZED_HOME="/home/oxidized"
OXIDIZED_CONFIG_DIR="/etc/oxidized"
BACKUP_DIR="/opt/oxidized-backups"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")

##############################################################################
# FUNZIONI DI UTILITÀ
##############################################################################

print_banner() {
    echo -e "${CYAN}"
    echo "╔════════════════════════════════════════════════════════════════════╗"
    echo "║                    OXIDIZED INSTALLER v2.0                        ║"
    echo "║              Installazione guidata per Ubuntu 24.04               ║"
    echo "║                     Ambiente VMware vSphere                       ║"
    echo "╚════════════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo -e "[$timestamp] [$level] $message" | tee -a "$LOG_FILE"
}

log_info() {
    echo -e "${GREEN}[INFO]${NC} $*"
    log "INFO" "$*"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $*"
    log "WARN" "$*"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*"
    log "ERROR" "$*"
}

log_debug() {
    echo -e "${BLUE}[DEBUG]${NC} $*"
    log "DEBUG" "$*"
}

prompt_user() {
    local prompt="$1"
    local default="$2"
    local response
    
    if [[ -n "$default" ]]; then
        echo -e "${CYAN}$prompt${NC} ${YELLOW}[default: $default]${NC}: "
    else
        echo -e "${CYAN}$prompt${NC}: "
    fi
    
    read -r response
    echo "${response:-$default}"
}

prompt_password() {
    local prompt="$1"
    local password
    
    echo -e "${CYAN}$prompt${NC}: "
    read -s password
    echo
    echo "$password"
}

confirm_action() {
    local prompt="$1"
    local response
    
    echo -e "${YELLOW}$prompt${NC} ${CYAN}[y/N]${NC}: "
    read -r response
    [[ "$response" =~ ^[Yy]$ ]]
}

##############################################################################
# CONTROLLI PRELIMINARI
##############################################################################

check_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "Questo script deve essere eseguito come root"
        echo -e "${RED}Esegui: sudo $0${NC}"
        exit 1
    fi
}

check_system() {
    log_info "Verifica requisiti sistema..."
    
    # Verifica versione Ubuntu
    if ! lsb_release -d | grep -q "Ubuntu 24.04"; then
        log_warn "Sistema non testato. Continuare comunque?"
        if ! confirm_action "Questo script è ottimizzato per Ubuntu 24.04."; then
            exit 1
        fi
    fi
    
    # Verifica memoria RAM (minimo 2GB raccomandati)
    local ram_mb=$(free -m | awk 'NR==2{printf "%.0f", $2}')
    if [[ $ram_mb -lt 1024 ]]; then
        log_warn "RAM insufficiente (${ram_mb}MB). Raccomandati almeno 2GB"
    fi
    
    # Verifica spazio disco (minimo 10GB)
    local disk_gb=$(df / | awk 'NR==2 {print int($4/1024/1024)}')
    if [[ $disk_gb -lt 5 ]]; then
        log_error "Spazio disco insufficiente (${disk_gb}GB). Richiesti almeno 10GB"
        exit 1
    fi
    
    log_info "Controlli sistema completati"
}

check_network_connectivity() {
    log_info "Verifica connettività di rete..."
    
    local test_urls=(
        "archive.ubuntu.com:80"
        "security.ubuntu.com:80"
        "rubygems.org:443"
        "github.com:443"
    )
    
    local failed_connections=0
    
    for url in "${test_urls[@]}"; do
        local host=${url%:*}
        local port=${url#*:}
        
        log_debug "Test connessione: $host:$port"
        
        if timeout 10 bash -c "</dev/tcp/$host/$port" 2>/dev/null; then
            log_info "✓ Connessione OK: $host:$port"
        else
            log_error "✗ Connessione FALLITA: $host:$port"
            ((failed_connections++))
        fi
    done
    
    if [[ $failed_connections -gt 0 ]]; then
        log_error "Rilevate $failed_connections connessioni fallite"
        echo -e "${RED}"
        echo "POSSIBILI CAUSE:"
        echo "• Firewall aziendale che blocca le connessioni"
        echo "• Proxy non configurato correttamente"
        echo "• Problemi DNS"
        echo "• Problemi di routing di rete"
        echo ""
        echo "SOLUZIONI SUGGERITE:"
        echo "• Aggiornare le policy del firewall aziendale"
        echo "• Configurare proxy HTTP/HTTPS se necessario"
        echo "• Verificare configurazione DNS (/etc/resolv.conf)"
        echo "• Contattare l'amministratore di rete"
        echo -e "${NC}"
        
        if ! confirm_action "Vuoi continuare comunque? L'installazione potrebbe fallire."; then
            exit 1
        fi
    fi
}

check_existing_installation() {
    if systemctl is-active --quiet oxidized 2>/dev/null; then
        log_warn "Rilevata installazione esistente di Oxidized"
        
        if confirm_action "Vuoi rimuovere l'installazione esistente e reinstallare?"; then
            log_info "Rimozione installazione esistente..."
            systemctl stop oxidized 2>/dev/null || true
            systemctl disable oxidized 2>/dev/null || true
            userdel -r "$OXIDIZED_USER" 2>/dev/null || true
            rm -rf "$OXIDIZED_CONFIG_DIR" 2>/dev/null || true
            rm -f /etc/systemd/system/oxidized.service 2>/dev/null || true
            systemctl daemon-reload
            log_info "Installazione esistente rimossa"
        else
            log_info "Installazione annullata dall'utente"
            exit 0
        fi
    fi
}

##############################################################################
# RACCOLTA PARAMETRI CONFIGURAZIONE
##############################################################################

collect_user_parameters() {
    log_info "Raccolta parametri di configurazione..."
    
    echo -e "${PURPLE}╔════════════════════════════════════════╗${NC}"
    echo -e "${PURPLE}║        PARAMETRI CONFIGURAZIONE        ║${NC}"
    echo -e "${PURPLE}╚════════════════════════════════════════╝${NC}"
    
    # Configurazione database
    echo -e "\n${CYAN}=== CONFIGURAZIONE DATABASE ===${NC}"
    DB_TYPE=$(prompt_user "Tipo database (file/mysql/postgresql)" "file")
    
    if [[ "$DB_TYPE" != "file" ]]; then
        DB_HOST=$(prompt_user "Hostname database" "localhost")
        DB_PORT=$(prompt_user "Porta database" "$([ "$DB_TYPE" = "mysql" ] && echo 3306 || echo 5432)")
        DB_NAME=$(prompt_user "Nome database" "oxidized")
        DB_USER=$(prompt_user "Username database" "oxidized")
        DB_PASS=$(prompt_password "Password database")
    fi
    
    # Configurazione repository Git
    echo -e "\n${CYAN}=== CONFIGURAZIONE GIT REPOSITORY ===${NC}"
    if confirm_action "Vuoi configurare un repository Git per il versioning delle configurazioni?"; then
        ENABLE_GIT=true
        GIT_REPO=$(prompt_user "URL repository Git" "")
        GIT_USER=$(prompt_user "Nome utente Git" "oxidized-bot")
        GIT_EMAIL=$(prompt_user "Email Git" "oxidized@$(hostname -d)")
    else
        ENABLE_GIT=false
    fi
    
    # Configurazione interfaccia web
    echo -e "\n${CYAN}=== CONFIGURAZIONE INTERFACCIA WEB ===${NC}"
    WEB_ENABLE=$(confirm_action "Vuoi abilitare l'interfaccia web?" && echo "true" || echo "false")
    
    if [[ "$WEB_ENABLE" = "true" ]]; then
        WEB_PORT=$(prompt_user "Porta interfaccia web" "8888")
        WEB_AUTH=$(confirm_action "Vuoi abilitare autenticazione HTTP Basic?" && echo "true" || echo "false")
        
        if [[ "$WEB_AUTH" = "true" ]]; then
            WEB_USERNAME=$(prompt_user "Username web" "admin")
            WEB_PASSWORD=$(prompt_password "Password web")
        fi
        
        # Configurazione Nginx (facoltativa)
        echo -e "\n${CYAN}=== CONFIGURAZIONE NGINX REVERSE PROXY ===${NC}"
        ENABLE_NGINX=$(confirm_action "Vuoi installare e configurare Nginx come reverse proxy?" && echo "true" || echo "false")
    else
        ENABLE_NGINX=false
    fi
    
    # Configurazione SSL/TLS (solo se Nginx è abilitato)
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        echo -e "\n${CYAN}=== CONFIGURAZIONE SSL/TLS ===${NC}"
        if confirm_action "Vuoi abilitare HTTPS?"; then
            ENABLE_SSL=true
            SSL_CERT_PATH=$(prompt_user "Percorso certificato SSL" "/etc/ssl/certs/oxidized.crt")
            SSL_KEY_PATH=$(prompt_user "Percorso chiave privata SSL" "/etc/ssl/private/oxidized.key")
        else
            ENABLE_SSL=false
        fi
    else
        ENABLE_SSL=false
    fi
    
    # Configurazione notifiche email
    echo -e "\n${CYAN}=== CONFIGURAZIONE EMAIL ===${NC}"
    if confirm_action "Vuoi configurare le notifiche email?"; then
        ENABLE_EMAIL=true
        SMTP_HOST=$(prompt_user "Server SMTP" "")
        SMTP_PORT=$(prompt_user "Porta SMTP" "587")
        SMTP_USER=$(prompt_user "Username SMTP" "")
        SMTP_PASS=$(prompt_password "Password SMTP")
        EMAIL_FROM=$(prompt_user "Email mittente" "$SMTP_USER")
        EMAIL_TO=$(prompt_user "Email destinatario" "")
    else
        ENABLE_EMAIL=false
    fi
    
    # Configurazione firewall
    echo -e "\n${CYAN}=== CONFIGURAZIONE FIREWALL ===${NC}"
    ENABLE_FIREWALL=$(confirm_action "Vuoi configurare il firewall UFW?" && echo "true" || echo "false")
    
    # Configurazione backup
    echo -e "\n${CYAN}=== CONFIGURAZIONE BACKUP ===${NC}"
    BACKUP_RETENTION=$(prompt_user "Giorni di retention backup" "30")
    
    echo -e "\n${GREEN}✓ Parametri raccolti con successo${NC}"
}

##############################################################################
# INSTALLAZIONE DIPENDENZE
##############################################################################

update_system() {
    log_info "Aggiornamento sistema..."
    
    apt-get update -qq
    apt-get upgrade -y -qq
    
    log_info "Sistema aggiornato"
}

install_dependencies() {
    log_info "Installazione dipendenze..."
    
    local packages=(
        "curl"
        "wget"
        "git"
        "build-essential"
        "zlib1g-dev"
        "libssl-dev"
        "libreadline-dev"
        "libyaml-dev"
        "libsqlite3-dev"
        "sqlite3"
        "libxml2-dev"
        "libxslt1-dev"
        "libcurl4-openssl-dev"
        "libffi-dev"
        "nodejs"
        "npm"
        "logrotate"
        "fail2ban"
    )
    
    # Aggiungi Nginx solo se richiesto
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        packages+=("nginx")
        log_debug "Nginx sarà installato"
    else
        log_debug "Nginx non sarà installato (su richiesta dell'utente)"
    fi
    
    # Aggiungi UFW se richiesto
    if [[ "$ENABLE_FIREWALL" = "true" ]]; then
        packages+=("ufw")
    fi
    
    # Aggiungi dipendenze specifiche per database
    if [[ "$DB_TYPE" = "mysql" ]]; then
        packages+=("default-mysql-client" "libmysqlclient-dev")
    elif [[ "$DB_TYPE" = "postgresql" ]]; then
        packages+=("postgresql-client" "libpq-dev")
    fi
    
    log_debug "Installazione pacchetti: ${packages[*]}"
    
    export DEBIAN_FRONTEND=noninteractive
    apt-get install -y -qq "${packages[@]}"
    
    log_info "Dipendenze installate"
}

install_ruby() {
    log_info "Installazione Ruby..."
    
    # Installa rbenv per gestione versione Ruby
    if [[ ! -d "/opt/rbenv" ]]; then
        git clone https://github.com/rbenv/rbenv.git /opt/rbenv
        git clone https://github.com/rbenv/ruby-build.git /opt/rbenv/plugins/ruby-build
    fi
    
    # Configura rbenv
    export PATH="/opt/rbenv/bin:$PATH"
    eval "$(/opt/rbenv/bin/rbenv init - bash)"
    
    # Installa Ruby 3.2.0 (versione stabile testata con Oxidized)
    local ruby_version="3.2.0"
    
    if ! rbenv versions | grep -q "$ruby_version"; then
        log_info "Compilazione Ruby $ruby_version (può richiedere diversi minuti)..."
        rbenv install "$ruby_version"
    fi
    
    rbenv global "$ruby_version"
    rbenv rehash
    
    # Configura rbenv per tutti gli utenti
    cat > /etc/profile.d/rbenv.sh << 'EOF'
export PATH="/opt/rbenv/bin:$PATH"
eval "$(rbenv init - bash)"
EOF
    
    # Aggiorna gem
    gem update --system --quiet
    gem install bundler --quiet
    
    log_info "Ruby $(ruby --version) installato"
}

##############################################################################
# CONFIGURAZIONE UTENTE E AMBIENTE
##############################################################################

create_oxidized_user() {
    log_info "Creazione utente oxidized..."
    
    # Crea utente di sistema
    if ! id "$OXIDIZED_USER" &>/dev/null; then
        useradd -r -m -s /bin/bash -d "$OXIDIZED_HOME" "$OXIDIZED_USER"
        log_info "Utente $OXIDIZED_USER creato"
    fi
    
    # Crea directory necessarie
    mkdir -p "$OXIDIZED_CONFIG_DIR"
    mkdir -p "$BACKUP_DIR"
    mkdir -p "$OXIDIZED_HOME/.ssh"
    mkdir -p "$OXIDIZED_HOME/logs"
    
    # Imposta permessi
    chown -R "$OXIDIZED_USER:$OXIDIZED_USER" "$OXIDIZED_HOME"
    chown -R "$OXIDIZED_USER:$OXIDIZED_USER" "$OXIDIZED_CONFIG_DIR"
    chown -R "$OXIDIZED_USER:$OXIDIZED_USER" "$BACKUP_DIR"
    chmod 700 "$OXIDIZED_HOME/.ssh"
    
    # Configura rbenv per utente oxidized
    sudo -u "$OXIDIZED_USER" bash << 'EOF'
echo 'export PATH="/opt/rbenv/bin:$PATH"' >> ~/.bashrc
echo 'eval "$(rbenv init - bash)"' >> ~/.bashrc
EOF
    
    log_info "Ambiente utente configurato"
}

##############################################################################
# INSTALLAZIONE OXIDIZED
##############################################################################

install_oxidized_gems() {
    log_info "Installazione Oxidized e dipendenze..."
    
    # Configura ambiente per installazione gem
    export PATH="/opt/rbenv/bin:$PATH"
    eval "$(/opt/rbenv/bin/rbenv init - bash)"
    
    local gems=(
        "oxidized"
        "oxidized-web"
        "oxidized-script"
    )
    
    # Aggiungi gem per database
    if [[ "$DB_TYPE" = "mysql" ]]; then
        gems+=("mysql2")
    elif [[ "$DB_TYPE" = "postgresql" ]]; then
        gems+=("pg")
    fi
    
    # Installa gem come utente oxidized
    for gem in "${gems[@]}"; do
        log_debug "Installazione gem: $gem"
        sudo -u "$OXIDIZED_USER" bash -c "
            export PATH='/opt/rbenv/bin:$PATH'
            eval \"\$(rbenv init - bash)\"
            gem install '$gem' --quiet
        "
    done
    
    log_info "Oxidized installato correttamente"
}

##############################################################################
# CONFIGURAZIONE OXIDIZED
##############################################################################

generate_oxidized_config() {
    log_info "Generazione configurazione Oxidized..."
    
    local config_file="$OXIDIZED_CONFIG_DIR/config"
    
    cat > "$config_file" << EOF
---
username: admin
password: admin
model: junos
resolve_dns: true
interval: 3600
use_syslog: false
debug: false
threads: 30
timeout: 20
retries: 3
prompt: !ruby/regexp /^([\w.@-]+[#>]\s?)$/
next_adds_job: false

input:
  default: ssh, telnet
  debug: false
  ssh:
    secure: false

output:
  default: git
EOF

    # Configurazione Git se abilitata
    if [[ "$ENABLE_GIT" = "true" ]]; then
        cat >> "$config_file" << EOF
  git:
    user: $GIT_USER
    email: $GIT_EMAIL
    repo: $BACKUP_DIR/configs.git
EOF
        
        # Inizializza repository Git
        sudo -u "$OXIDIZED_USER" bash << EOF
cd $BACKUP_DIR
git init --bare configs.git
git clone configs.git configs
cd configs
git config user.name "$GIT_USER"
git config user.email "$GIT_EMAIL"
EOF
    else
        cat >> "$config_file" << EOF
  file:
    directory: $BACKUP_DIR/configs
EOF
    fi
    
    # Configurazione database
    if [[ "$DB_TYPE" != "file" ]]; then
        cat >> "$config_file" << EOF

source:
  default: $DB_TYPE
  $DB_TYPE:
    adapter: $DB_TYPE
    host: $DB_HOST
    port: $DB_PORT
    database: $DB_NAME
    username: $DB_USER
    password: $DB_PASS
    table: devices
EOF
    else
        cat >> "$config_file" << EOF

source:
  default: csv
  csv:
    file: $OXIDIZED_CONFIG_DIR/devices.csv
    delimiter: !ruby/regexp /[,;]/
    map:
      name: 0
      model: 1
      ip: 2
      group: 3
EOF
        
        # Crea file CSV di esempio
        cat > "$OXIDIZED_CONFIG_DIR/devices.csv" << EOF
# name,model,ip,group
# router1,ios,192.168.1.1,routers
# switch1,ios,192.168.1.2,switches
EOF
    fi
    
    # Configurazione web se abilitata
    if [[ "$WEB_ENABLE" = "true" ]]; then
        cat >> "$config_file" << EOF

rest: 0.0.0.0:$WEB_PORT
EOF
        
        if [[ "$WEB_AUTH" = "true" ]]; then
            # Genera hash password per HTTP Basic Auth
            local password_hash=$(echo -n "$WEB_PASSWORD" | openssl dgst -sha256 -binary | base64)
            
            cat >> "$config_file" << EOF

web_auth:
  enabled: true
  username: $WEB_USERNAME
  password: $password_hash
EOF
        fi
    fi
    
    # Configurazione notifiche email
    if [[ "$ENABLE_EMAIL" = "true" ]]; then
        cat >> "$config_file" << EOF

email:
  smtp_server: $SMTP_HOST
  smtp_port: $SMTP_PORT
  smtp_username: $SMTP_USER
  smtp_password: $SMTP_PASS
  from_address: $EMAIL_FROM
  to_address: $EMAIL_TO
EOF
    fi
    
    # Imposta permessi
    chown "$OXIDIZED_USER:$OXIDIZED_USER" "$config_file"
    chmod 640 "$config_file"
    
    log_info "Configurazione generata: $config_file"
}

generate_device_models_config() {
    log_info "Configurazione modelli dispositivi..."
    
    # Crea directory per modelli personalizzati
    mkdir -p "$OXIDIZED_CONFIG_DIR/models"
    
    # Genera configurazione modelli comuni
    cat > "$OXIDIZED_CONFIG_DIR/models/custom_ios.rb" << 'EOF'
class CustomIOS < Oxidized::Model
  using Refinements
  
  prompt /^([\w.@()-\/]+[#>]\s?)$/
  comment '! '
  
  cmd :all do |cfg|
    cfg.each_line.to_a[1..-2].join
  end
  
  cmd :secret do |cfg|
    cfg.gsub! /^(snmp-server community).*/, '\\1 <configuration removed>'
    cfg.gsub! /^(password ).*/, '\\1 <configuration removed>'
    cfg.gsub! /^(enable password ).*/, '\\1 <configuration removed>'
    cfg.gsub! /^(enable secret ).*/, '\\1 <configuration removed>'
    cfg.gsub! /^(username .* password).*/, '\\1 <configuration removed>'
    cfg
  end
  
  cmd 'show version' do |cfg|
    comment cfg
  end
  
  cmd 'show inventory' do |cfg|
    comment cfg
  end
  
  cmd 'show running-config' do |cfg|
    cfg = cmd :secret do |cfg|
    cfg.gsub! /^Current configuration : [^\r\n]*\r?\n/, ''
    cfg.gsub! /^! Last configuration change at [^\r\n]*\r?\n/, ''
    cfg.gsub! /^! NVRAM config last updated at [^\r\n]*\r?\n/, ''
    cfg.gsub! /^ntp clock-period [^\r\n]*\r?\n/, ''
    cfg.gsub! /^crypto key generate rsa general-keys modulus [^\r\n]*\r?\n/, ''
    cfg
  end
  
  cfg :telnet do
    username /^Username:/
    password /^Password:/
  end
  
  cfg :telnet, :ssh do
    post_login 'terminal length 0'
    post_login 'terminal width 0'
    pre_logout 'exit'
  end
end
EOF
    
    chown -R "$OXIDIZED_USER:$OXIDIZED_USER" "$OXIDIZED_CONFIG_DIR/models"
    
    log_info "Modelli dispositivi configurati"
}

##############################################################################
# SERVIZI E SICUREZZA
##############################################################################

create_systemd_service() {
    log_info "Configurazione servizio systemd..."
    
    cat > /etc/systemd/system/oxidized.service << EOF
[Unit]
Description=Oxidized Network Configuration Backup
After=network.target
Wants=network.target

[Service]
Type=simple
User=$OXIDIZED_USER
Group=$OXIDIZED_USER
WorkingDirectory=$OXIDIZED_HOME
Environment=PATH=/opt/rbenv/bin:/usr/local/bin:/usr/bin:/bin
Environment=RBENV_ROOT=/opt/rbenv
ExecStartPre=/bin/bash -c 'eval "\$(/opt/rbenv/bin/rbenv init - bash)" && rbenv global 3.2.0'
ExecStart=/bin/bash -c 'eval "\$(/opt/rbenv/bin/rbenv init - bash)" && oxidized'
Restart=always
RestartSec=10
StandardOutput=journal
StandardError=journal
SyslogIdentifier=oxidized

# Sicurezza
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=$OXIDIZED_HOME $OXIDIZED_CONFIG_DIR $BACKUP_DIR /var/log
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictRealtime=true
RestrictSUIDSGID=true
RemoveIPC=true
PrivateDevices=true

[Install]
WantedBy=multi-user.target
EOF
    
    # Ricarica daemon e abilita servizio
    systemctl daemon-reload
    systemctl enable oxidized
    
    log_info "Servizio systemd configurato"
}

configure_logrotate() {
    log_info "Configurazione rotazione log..."
    
    cat > /etc/logrotate.d/oxidized << EOF
$OXIDIZED_HOME/logs/*.log {
    daily
    rotate $BACKUP_RETENTION
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    su $OXIDIZED_USER $OXIDIZED_USER
}
EOF
    
    log_info "Rotazione log configurata"
}

configure_nginx_reverse_proxy() {
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        log_info "Configurazione Nginx reverse proxy..."
        
        # Rimuovi configurazione default
        rm -f /etc/nginx/sites-enabled/default
        
        # Genera configurazione Oxidized
        local nginx_config="/etc/nginx/sites-available/oxidized"
        
        cat > "$nginx_config" << EOF
server {
    listen 80;
    server_name $(hostname -f) $(hostname -s) _;
    
    # Redirect HTTP to HTTPS
    return 301 https://\$server_name\$request_uri;
}

server {
EOF
        
        if [[ "$ENABLE_SSL" = "true" ]]; then
            cat >> "$nginx_config" << EOF
    listen 443 ssl http2;
    
    ssl_certificate $SSL_CERT_PATH;
    ssl_certificate_key $SSL_KEY_PATH;
    
    # SSL Security
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers ECDHE-RSA-AES256-GCM-SHA512:DHE-RSA-AES256-GCM-SHA512:ECDHE-RSA-AES256-GCM-SHA384;
    ssl_prefer_server_ciphers off;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 10m;
    
    # HSTS
    add_header Strict-Transport-Security "max-age=31536000; includeSubdomains; preload";
EOF
        else
            cat >> "$nginx_config" << EOF
    listen 80;
EOF
        fi
        
        cat >> "$nginx_config" << EOF
    
    server_name $(hostname -f) $(hostname -s) _;
    
    # Security Headers
    add_header X-Frame-Options DENY;
    add_header X-Content-Type-Options nosniff;
    add_header X-XSS-Protection "1; mode=block";
    add_header Referrer-Policy "strict-origin-when-cross-origin";
    
    # Logging
    access_log /var/log/nginx/oxidized-access.log;
    error_log /var/log/nginx/oxidized-error.log;
    
    location / {
        proxy_pass http://127.0.0.1:$WEB_PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        
        # Timeout
        proxy_connect_timeout 30s;
        proxy_send_timeout 30s;
        proxy_read_timeout 30s;
    }
    
    # Static files caching
    location ~* \.(css|js|png|jpg|jpeg|gif|ico|svg)$ {
        expires 1y;
        add_header Cache-Control "public, immutable";
    }
}
EOF
        
        # Abilita sito
        ln -sf "$nginx_config" /etc/nginx/sites-enabled/oxidized
        
        # Test configurazione
        nginx -t
        systemctl reload nginx
        
        log_info "Nginx reverse proxy configurato"
    else
        log_info "Configurazione Nginx saltata su richiesta dell'utente"
    fi
}

configure_ssl_certificates() {
    if [[ "$ENABLE_SSL" = "true" ]]; then
        log_info "Configurazione certificati SSL..."
        
        # Crea directory per certificati
        mkdir -p "$(dirname "$SSL_CERT_PATH")"
        mkdir -p "$(dirname "$SSL_KEY_PATH")"
        
        # Se i certificati non esistono, crea certificato self-signed
        if [[ ! -f "$SSL_CERT_PATH" ]] || [[ ! -f "$SSL_KEY_PATH" ]]; then
            log_warn "Generazione certificato self-signed per test..."
            
            openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
                -keyout "$SSL_KEY_PATH" \
                -out "$SSL_CERT_PATH" \
                -subj "/C=IT/ST=Italy/L=City/O=Organization/CN=$(hostname -f)"
            
            chmod 600 "$SSL_KEY_PATH"
            chmod 644 "$SSL_CERT_PATH"
            
            log_warn "Certificato self-signed generato. Sostituire con certificato valido per produzione!"
        fi
        
        log_info "Certificati SSL configurati"
    fi
}

configure_firewall() {
    if [[ "$ENABLE_FIREWALL" = "true" ]]; then
        log_info "Configurazione firewall UFW..."
        
        # Reset firewall
        ufw --force reset
        
        # Policy di default
        ufw default deny incoming
        ufw default allow outgoing
        
        # Regole base
        ufw allow ssh
        
        # Regole Oxidized
        if [[ "$WEB_ENABLE" = "true" ]]; then
            if [[ "$ENABLE_NGINX" = "true" ]]; then
                # Se Nginx è abilitato, apri porte 80/443
                ufw allow 80/tcp
                if [[ "$ENABLE_SSL" = "true" ]]; then
                    ufw allow 443/tcp
                fi
            else
                # Se Nginx non è abilitato, apri solo la porta Oxidized
                ufw allow "$WEB_PORT/tcp"
            fi
        fi
        
        # Abilita firewall
        ufw --force enable
        
        log_info "Firewall UFW configurato e abilitato"
    else
        log_info "Configurazione firewall UFW saltata su richiesta dell'utente"
    fi
}

configure_fail2ban() {
    log_info "Configurazione Fail2ban..."
    
    # Configurazione jail SSH
    local fail2ban_config="/etc/fail2ban/jail.d/oxidized.conf"
    
    cat > "$fail2ban_config" << 'EOF'
[DEFAULT]
bantime = 3600
findtime = 600
maxretry = 5

[sshd]
enabled = true
port = ssh
filter = sshd
logpath = /var/log/auth.log
maxretry = 3
EOF
    
    # Aggiungi jail Nginx solo se abilitato
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        cat >> "$fail2ban_config" << 'EOF'

[nginx-http-auth]
enabled = true
filter = nginx-http-auth
logpath = /var/log/nginx/oxidized-error.log
maxretry = 3
EOF
    fi
    
    systemctl restart fail2ban
    
    log_info "Fail2ban configurato"
}

##############################################################################
# FINALIZZAZIONE E TEST
##############################################################################

finalize_installation() {
    log_info "Finalizzazione installazione..."
    
    # Avvio servizio
    systemctl start oxidized
    
    # Attendi avvio
    sleep 5
    
    # Verifica stato
    if systemctl is-active --quiet oxidized; then
        log_info "✓ Servizio Oxidized avviato correttamente"
    else
        log_error "✗ Errore avvio servizio Oxidized"
        journalctl -u oxidized --no-pager -n 20
        return 1
    fi
    
    # Test connettività web
    if [[ "$WEB_ENABLE" = "true" ]]; then
        if curl -sf "http://localhost:$WEB_PORT" >/dev/null 2>&1; then
            log_info "✓ Interfaccia web accessibile"
        else
            log_warn "✗ Interfaccia web non accessibile"
        fi
    fi
    
    log_info "Installazione completata con successo!"
}

show_installation_summary() {
    echo -e "\n${GREEN}╔════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║                    INSTALLAZIONE COMPLETATA!                       ║${NC}"
    echo -e "${GREEN}╚════════════════════════════════════════════════════════════════════╝${NC}"
    
    echo -e "\n${CYAN}=== RIEPILOGO CONFIGURAZIONE ===${NC}"
    echo -e "• Utente Oxidized: ${GREEN}$OXIDIZED_USER${NC}"
    echo -e "• Directory configurazione: ${GREEN}$OXIDIZED_CONFIG_DIR${NC}"
    echo -e "• Directory backup: ${GREEN}$BACKUP_DIR${NC}"
    echo -e "• Database: ${GREEN}$DB_TYPE${NC}"
    
    if [[ "$WEB_ENABLE" = "true" ]]; then
        if [[ "$ENABLE_NGINX" = "true" ]]; then
            echo -e "• Nginx reverse proxy: ${GREEN}Abilitato${NC}"
            echo -e "• Interfaccia web: ${GREEN}http://$(hostname -f)${NC}"
            if [[ "$ENABLE_SSL" = "true" ]]; then
                echo -e "• HTTPS: ${GREEN}https://$(hostname -f)${NC}"
            fi
        else
            echo -e "• Nginx reverse proxy: ${YELLOW}Disabilitato${NC}"
            echo -e "• Interfaccia web: ${GREEN}http://$(hostname -f):$WEB_PORT${NC}"
        fi
    fi
    
    if [[ "$ENABLE_GIT" = "true" ]]; then
        echo -e "• Repository Git: ${GREEN}$BACKUP_DIR/configs.git${NC}"
    fi
    
    if [[ "$ENABLE_FIREWALL" = "true" ]]; then
        echo -e "• Firewall UFW: ${GREEN}Abilitato${NC}"
    else
        echo -e "• Firewall UFW: ${YELLOW}Disabilitato${NC}"
    fi
    
    echo -e "\n${CYAN}=== COMANDI UTILI ===${NC}"
    echo -e "• Status servizio: ${YELLOW}systemctl status oxidized${NC}"
    echo -e "• Log servizio: ${YELLOW}journalctl -u oxidized -f${NC}"
    echo -e "• Restart servizio: ${YELLOW}systemctl restart oxidized${NC}"
    echo -e "• File configurazione: ${YELLOW}$OXIDIZED_CONFIG_DIR/config${NC}"
    
    if [[ "$DB_TYPE" = "file" ]]; then
        echo -e "• Dispositivi: ${YELLOW}$OXIDIZED_CONFIG_DIR/devices.csv${NC}"
    fi
    
    if [[ "$ENABLE_FIREWALL" = "true" ]]; then
        echo -e "• Status firewall: ${YELLOW}ufw status${NC}"
        echo -e "• Gestione firewall: ${YELLOW}ufw [allow|deny] [port/service]${NC}"
    fi
    
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        echo -e "• Status Nginx: ${YELLOW}systemctl status nginx${NC}"
        echo -e "• Test config Nginx: ${YELLOW}nginx -t${NC}"
    fi
    
    echo -e "\n${CYAN}=== PROSSIMI PASSI ===${NC}"
    echo -e "1. ${YELLOW}Configurare i dispositivi da monitorare${NC}"
    if [[ "$DB_TYPE" = "file" ]]; then
        echo -e "   Modificare: $OXIDIZED_CONFIG_DIR/devices.csv"
    else
        echo -e "   Popolare database: $DB_NAME"
    fi
    
    echo -e "2. ${YELLOW}Verificare credenziali dispositivi${NC}"
    echo -e "   Username/password configurati nel config"
    
    echo -e "3. ${YELLOW}Testare connettività ai dispositivi${NC}"
    echo -e "   Verificare SSH/Telnet accessibilità"
    
    if [[ "$ENABLE_SSL" = "true" ]]; then
        echo -e "4. ${YELLOW}Sostituire certificato SSL self-signed${NC}"
        echo -e "   Certificato: $SSL_CERT_PATH"
        echo -e "   Chiave: $SSL_KEY_PATH"
    fi
    
    echo -e "\n${GREEN}Log installazione salvato in: $LOG_FILE${NC}"
    
    if [[ "$WEB_ENABLE" = "true" ]]; then
        if [[ "$ENABLE_NGINX" = "true" ]]; then
            echo -e "\n${PURPLE}🌐 Accedi all'interfaccia web: ${YELLOW}http://$(hostname -f)${NC}"
            if [[ "$ENABLE_SSL" = "true" ]]; then
                echo -e "${PURPLE}🔒 HTTPS: ${YELLOW}https://$(hostname -f)${NC}"
            fi
        else
            echo -e "\n${PURPLE}🌐 Accedi all'interfaccia web: ${YELLOW}http://$(hostname -f):$WEB_PORT${NC}"
        fi
        
        if [[ "$WEB_AUTH" = "true" ]]; then
            echo -e "${PURPLE}   Username: ${YELLOW}$WEB_USERNAME${NC}"
            echo -e "${PURPLE}   Password: ${YELLOW}[configurata dall'utente]${NC}"
        fi
    fi
}

##############################################################################
# GESTIONE ERRORI
##############################################################################

cleanup_on_error() {
    log_error "Errore durante installazione. Pulizia in corso..."
    
    # Stop servizi
    systemctl stop oxidized 2>/dev/null || true
    systemctl disable oxidized 2>/dev/null || true
    
    # Rimuovi file di configurazione
    rm -f /etc/systemd/system/oxidized.service
    
    if [[ "$ENABLE_NGINX" = "true" ]]; then
        rm -f /etc/nginx/sites-enabled/oxidized
        systemctl reload nginx 2>/dev/null || true
    fi
    
    systemctl daemon-reload
    
    log_error "Pulizia completata. Controlla i log per dettagli dell'errore."
}

trap cleanup_on_error ERR

##############################################################################
# FUNZIONE PRINCIPALE
##############################################################################

main() {
    print_banner
    
    # Inizializza log
    touch "$LOG_FILE"
    chmod 644 "$LOG_FILE"
    
    log_info "=== AVVIO INSTALLAZIONE OXIDIZED ==="
    
    # Controlli preliminari
    check_root
    check_system
    check_network_connectivity
    check_existing_installation
    
    # Raccolta parametri
    collect_user_parameters
    
    # Installazione sistema
    update_system
    install_dependencies
    install_ruby
    
    # Configurazione ambiente
    create_oxidized_user
    install_oxidized_gems
    
    # Configurazione Oxidized
    generate_oxidized_config
    generate_device_models_config
    
    # Servizi e sicurezza
    create_systemd_service
    configure_logrotate
    configure_ssl_certificates
    configure_nginx_reverse_proxy
    configure_firewall
    configure_fail2ban
    
    # Finalizzazione
    finalize_installation
    show_installation_summary
    
    log_info "=== INSTALLAZIONE COMPLETATA CON SUCCESSO ==="
}

##############################################################################
# ESECUZIONE
##############################################################################

main "$@"