# syntax=docker/dockerfile:1.7
# The launcher always pulls and reports the current manifest digest for this
# maintained quality base before it runs a derived image.
ARG BASE_IMAGE=debian:trixie-slim
FROM ${BASE_IMAGE}

ARG TARGETARCH
ARG RUSTUP_INIT_VERSION=1.28.2
ARG RUST_STABLE=1.85.0
ARG RUST_NIGHTLY=nightly-2025-02-20
ARG CARGO_LLVM_COV_VERSION=0.6.21

ENV CARGO_BUILD_JOBS=1 RUST_TEST_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
ENV RUSTUP_HOME=/opt/rustup
ENV CARGO_HOME=/opt/cargo
ENV PATH=/opt/cargo/bin:${PATH}

# Use the same Debian compiler packages for package dependencies and pinned
# rustup versions for actual macro/build/coverage execution.
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates && \
	printf '%s\n' \
		'deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian trixie-backports main' \
		> /etc/apt/sources.list.d/rpt-compiler-backports.list && \
	apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
		ca-certificates cargo/trixie-backports cppcheck curl/trixie-backports debhelper doxygen dpkg-dev \
		g++ gcc git graphviz libusb-1.0-0-dev make pkg-config python3 rustc/trixie-backports shellcheck && \
	rm -rf /var/lib/apt/lists/*

# rustup-init is pinned and verified per supported native architecture.  It
# installs the exact stable project toolchain plus a coverage-only nightly.
RUN case "${TARGETARCH}" in \
		amd64) rustup_host=x86_64-unknown-linux-gnu; rustup_sha=20a06e644b0d9bd2fbdbfd52d42540bdde820ea7df86e92e533c073da0cdd43c ;; \
		arm64) rustup_host=aarch64-unknown-linux-gnu; rustup_sha=e3853c5a252fca15252d07cb23a1bdd9377a8c6f3efa01531109281ae47f841c ;; \
		*) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
	esac; \
	curl --proto '=https' --tlsv1.2 --fail --silent --show-error \
		"https://static.rust-lang.org/rustup/archive/${RUSTUP_INIT_VERSION}/${rustup_host}/rustup-init" \
		--output /tmp/rustup-init; \
	echo "${rustup_sha}  /tmp/rustup-init" | sha256sum --check --status; \
	chmod 0755 /tmp/rustup-init; \
	RUSTUP_INIT_SKIP_PATH_CHECK=yes /tmp/rustup-init -y --no-modify-path --default-toolchain none; \
	rm -f /tmp/rustup-init

# Branch coverage remains a Rust nightly capability.  Keep it isolated from
# the project's stable build toolchain and pin both tools for repeatable gates.
RUN rustup toolchain install "${RUST_STABLE}" --profile minimal --component clippy --component rustfmt && \
	rustup toolchain install "${RUST_NIGHTLY}" --profile minimal --component llvm-tools-preview && \
	rustup default "${RUST_STABLE}"

# The official prebuilt tool has the same pinned application version. Verify
# downloaded bytes before extracting anything into the quality environment.
RUN set -eu; case "${TARGETARCH}" in \
		amd64) host=x86_64-unknown-linux-gnu; sha=57f491aedf7cdb261538ceb49cbb1ee9d27df7ca205a5e1a009caaf5cb911afb ;; \
		arm64) host=aarch64-unknown-linux-gnu; sha=8187c40fa3cbef6fe65e426bee24ddcfefee943dc68bdb0617f0293a092941af ;; \
		*) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
	esac; \
	curl --proto '=https' --tlsv1.2 -fsSL \
		"https://github.com/taiki-e/cargo-llvm-cov/releases/download/v${CARGO_LLVM_COV_VERSION}/cargo-llvm-cov-${host}.tar.gz" \
		-o /tmp/cargo-llvm-cov.tar.gz; \
	printf '%s  %s\n' "$sha" /tmp/cargo-llvm-cov.tar.gz | sha256sum --check --status; \
	tar -xzf /tmp/cargo-llvm-cov.tar.gz -C /opt/cargo/bin cargo-llvm-cov; \
	rm -f /tmp/cargo-llvm-cov.tar.gz; \
	cargo +"${RUST_NIGHTLY}" llvm-cov --version

# Resolve the released signaling ABI only through the signed public index.
RUN DEBIAN_FRONTEND=noninteractive apt-get update && \
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends gnupg && \
	curl -fL --proto '=https' --tlsv1.2 \
		https://cpeter1207.github.io/USBRadioPlus/usbradioplus-archive-keyring.gpg \
		-o /tmp/usbradioplus-archive-keyring.gpg && \
	fingerprint=$(gpg --batch --quiet --show-keys --with-colons \
		/tmp/usbradioplus-archive-keyring.gpg | awk -F: '$1 == "fpr" { print $10; exit }') && \
	test "$fingerprint" = A0D5A79E0F5C45E9E63679950951502BAC795E55 && \
	install -d -m 0755 /etc/apt/keyrings && \
	install -m 0644 /tmp/usbradioplus-archive-keyring.gpg /etc/apt/keyrings/usbradioplus.gpg && \
	rm -f /tmp/usbradioplus-archive-keyring.gpg && \
	printf 'deb [signed-by=/etc/apt/keyrings/usbradioplus.gpg] https://cpeter1207.github.io/USBRadioPlus trixie main\n' \
		> /etc/apt/sources.list.d/usbradioplus.list && \
	apt-get update && \
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
		librptadvsignaling1=0.1.0~alpha1-1 librptadvsignaling-dev=0.1.0~alpha1-1 && \
	rm -rf /var/lib/apt/lists/*

ENV RPTADV_COVERAGE_TOOLCHAIN=${RUST_NIGHTLY}

WORKDIR /workspace
