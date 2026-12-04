FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends python3 squashfs-tools && rm -rf /var/lib/apt/lists/*
COPY worker.py /opt/recomp/worker.py
ENTRYPOINT ["/usr/bin/python3", "-u", "/opt/recomp/worker.py"]
