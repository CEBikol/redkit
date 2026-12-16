# Сборка:  docker build -t pentest-kit .
# Запуск:   docker run -it --rm --network host --cap-add NET_RAW --cap-add NET_ADMIN pentest-kit
# (host-сеть и capabilities нужны для arp-scan, Responder, mitm6;
#  для обычного nmap/nxc достаточно docker run -it --rm pentest-kit)
FROM debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive
COPY . /opt/my-setup

RUN chmod +x /opt/my-setup/setup.sh \
    && /opt/my-setup/setup.sh --profile=container --yes \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /root
CMD ["/usr/bin/zsh"]
