#!/bin/bash

# ==========================================
# Script de Troubleshooting - SO e JBoss
# ==========================================

CRITICAL_THRESHOLD=90

# Cores para o terminal
RED='\033[1;31m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Limpa a tela
clear

# Função para checar e exibir alertas
check_threshold() {
    local value=$1
    local metric_name=$2
    
    # Arredonda o valor para inteiro para facilitar a comparação no bash
    local int_value=$(printf "%.0f" "$value" 2>/dev/null)

    if [ -z "$int_value" ]; then
        echo -e "${YELLOW}[?] Não foi possível ler a métrica: $metric_name${NC}"
        return
    fi

    if [ "$int_value" -ge "$CRITICAL_THRESHOLD" ]; then
        echo -e "${RED}[CRÍTICO] $metric_name está em ${int_value}% ! (>= ${CRITICAL_THRESHOLD}%)${NC}"
    else
        echo -e "${GREEN}[OK] $metric_name está em ${int_value}%${NC}"
    fi
}

check_os() {
    echo -e "\n--- Análise de CPU e Memória (SO) ---"
    
    # Coleta CPU (Pega a média de 2 amostras do vmstat para precisão)
    local cpu_idle=$(vmstat 1 2 | tail -1 | awk '{print $15}')
    local cpu_used=$((100 - cpu_idle))
    check_threshold "$cpu_used" "Uso de CPU"

    # Coleta Memória RAM
    local mem_used=$(free | awk '/Mem/{printf("%.0f"), $3/$2*100}')
    check_threshold "$mem_used" "Uso de Memória RAM"

    # Coleta Swap
    local swap_used=$(free | awk '/Swap/{if($2>0)printf("%.0f", $3/$2*100); else print 0}')
    check_threshold "$swap_used" "Uso de Memória Swap"
}

check_disk() {
    echo -e "\n--- Análise de Armazenamento (Discos) ---"
    
    # Verifica todos os discos montados (ignorando tmpfs)
    df -h | grep '^/dev/' | while read -r line; do
        disk_usage=$(echo "$line" | awk '{print $5}' | sed 's/%//')
        disk_mount=$(echo "$line" | awk '{print $6}')
        check_threshold "$disk_usage" "Disco montado em $disk_mount"
    done
}

get_jboss_pid() {
    # Tenta achar o PID buscando por jboss ou wildfly
    pgrep -f "jboss|wildfly" | head -n 1
}

check_jvm() {
    echo -e "\n--- Análise da JVM (JBoss) ---"
    
    JBOSS_PID=$(get_jboss_pid)

    if [ -z "$JBOSS_PID" ]; then
        echo -e "${YELLOW}[!] Nenhum processo JBoss/WildFly encontrado em execução.${NC}"
        return
    fi

    echo "PID do JBoss encontrado: $JBOSS_PID"

    # Checa se o jstat está disponível
    if ! command -v jstat &> /dev/null; then
        echo -e "${YELLOW}[!] O utilitário 'jstat' não foi encontrado. Verifique se o JDK está instalado e no PATH.${NC}"
        return
    fi

    # Puxa as métricas de Garbage Collection da JVM
    local gc_stats=$(jstat -gcutil $JBOSS_PID 1000 1 | tail -n 1)
    
    # Extrai Eden(E), Old(O) e Metaspace(M)
    local eden_space=$(echo "$gc_stats" | awk '{print $3}')
    local old_space=$(echo "$gc_stats" | awk '{print $4}')
    local meta_space=$(echo "$gc_stats" | awk '{print $5}')

    echo -e "Analisando áreas de memória da JVM..."
    check_threshold "$eden_space" "JVM - Eden Space (Novos Objetos)"
    check_threshold "$old_space"  "JVM - Old Gen (Memória de Longa Duração)"
    check_threshold "$meta_space" "JVM - Metaspace (Classes carregadas)"

    if [ $(printf "%.0f" "$old_space") -ge "$CRITICAL_THRESHOLD" ]; then
        echo -e "${RED}[ALERTA] A área Old Gen está quase cheia! O JBoss pode estar sofrendo congelamentos por causa de 'Full GC' (Garbage Collection).${NC}"
    fi
}

generate_thread_dump() {
    echo -e "\n--- Gerando Thread Dump ---"
    
    JBOSS_PID=$(get_jboss_pid)

    if [ -z "$JBOSS_PID" ]; then
        echo -e "${YELLOW}[!] Nenhum processo JBoss/WildFly encontrado.${NC}"
        return
    fi

    if ! command -v jstack &> /dev/null; then
        echo -e "${YELLOW}[!] O utilitário 'jstack' não foi encontrado.${NC}"
        return
    fi

    local timestamp=$(date +"%Y%m%d_%H%M%S")
    local filename="/tmp/jboss_threaddump_${timestamp}.txt"
    
    echo "Capturando estado das threads do PID $JBOSS_PID..."
    jstack $JBOSS_PID > "$filename"
    echo -e "${GREEN}[OK] Thread dump salvo em: $filename${NC}"
    echo "Dica: Analise este arquivo procurando por threads com status 'BLOCKED' ou 'DEADLOCK'."
}

# Menu Interativo
while true; do
    echo -e "\n=============================================="
    echo " MENU DE DIAGNÓSTICO RÁPIDO - JBOSS/LINUX"
    echo -e "==============================================\n"
    echo "1) Verificar CPU e Memória do SO"
    echo "2) Verificar Espaço em Discos"
    echo "3) Verificar Saúde da Memória do JBoss (JVM)"
    echo "4) Gerar 'Thread Dump' do JBoss (Snapshot)"
    echo "5) Executar Diagnóstico Completo (Opções 1 a 3)"
    echo "0) Sair"
    echo -n "Escolha uma opção: "
    read opcao

    case $opcao in
        1) check_os ;;
        2) check_disk ;;
        3) check_jvm ;;
        4) generate_thread_dump ;;
        5) 
            check_os
            check_disk
            check_jvm
            ;;
        0) 
            echo "Saindo..."
            exit 0 
            ;;
        *) 
            echo -e "${RED}Opção inválida!${NC}" 
            ;;
    esac
done
