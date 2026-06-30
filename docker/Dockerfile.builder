# Tegra Yocto builder image. Trimmed clone of the drone-os builder: just the
# Yocto host dependencies + the setup-env entrypoint. Run with
# --user $(id -u):$(id -g) so bind-mounted files are host-owned (no baked USER).
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        bc \
        build-essential \
        ca-certificates \
        chrpath \
        cpio \
        curl \
        debianutils \
        diffstat \
        file \
        gawk \
        gcc-multilib \
        git-core \
        git-lfs \
        gnupg \
        iproute2 \
        iputils-ping \
        libacl1 \
        liblz4-tool \
        libgnutls28-dev \
        libssl-dev \
        locales \
        lzop \
        net-tools \
        openssh-client \
        python3 \
        python3-git \
        python3-jinja2 \
        python3-pexpect \
        python3-pip \
        python3-subunit \
        rsync \
        socat \
        sudo \
        tar \
        texinfo \
        unzip \
        vim \
        wget \
        xz-utils \
        zstd \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

RUN locale-gen en_US.UTF-8 && update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8

# Yocto's setup-env uses `source`, so /bin/sh must be bash, not dash.
RUN rm /bin/sh && ln -s bash /bin/sh

# Some CDNs block the default Wget UA.
RUN printf 'user_agent = yocto-fetch (tegra-os)\n' >> /etc/wgetrc

# Trust all dirs so bitbake's git fetcher works across the --user mapping.
RUN git config --system --add safe.directory "*"

COPY builder-bashrc.sh /tmp/builder-bashrc.sh
RUN cat /tmp/builder-bashrc.sh >> /etc/bash.bashrc && rm /tmp/builder-bashrc.sh

COPY entrypoint.sh /entrypoint.sh
RUN chmod 755 /entrypoint.sh

WORKDIR /workspace
ENTRYPOINT ["/entrypoint.sh"]
CMD ["bash"]
