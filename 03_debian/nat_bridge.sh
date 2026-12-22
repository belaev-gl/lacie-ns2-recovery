#!/bin/bash
# Временный NAT: сеть 192.168.0.x (NAS) → интернет через USB-адаптер ноутбука.
# Роутер 192.168.0.1 без WAN. Идемпотентно: можно запускать повторно.
# Запуск после ребута ноутбука: sudo bash /projects/lacie-nas-repair/nat_bridge.sh
set -e

sysctl -w net.ipv4.ip_forward=1

iptables -t nat -C POSTROUTING -s 192.168.0.0/24 ! -o wlo1 -j MASQUERADE 2>/dev/null \
  || iptables -t nat -A POSTROUTING -s 192.168.0.0/24 ! -o wlo1 -j MASQUERADE

iptables -C FORWARD -i wlo1 -o enx+ -j ACCEPT 2>/dev/null \
  || iptables -A FORWARD -i wlo1 -o enx+ -j ACCEPT

iptables -C FORWARD -i enx+ -o wlo1 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT 2>/dev/null \
  || iptables -A FORWARD -i enx+ -o wlo1 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT

DEV=$(ip route get 8.8.8.8 | grep -oP 'dev \K\S+')
echo "NAT готов: 192.168.0.0/24 выходит в интернет через $DEV"
