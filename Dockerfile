# syntax=docker/dockerfile:1

# Tailscale publishes derper as source (there is no official derper package).
# Keep this pin explicit so a rebuild is reproducible and upgrades are deliberate.
ARG TAILSCALE_VERSION=v1.104.7

FROM golang:1.27.4-alpine AS builder
ARG TAILSCALE_VERSION
# Override with a reachable mirror (e.g. https://goproxy.cn,direct) where
# proxy.golang.org is blocked.
ARG GOPROXY=https://proxy.golang.org,direct
ENV GOPROXY=${GOPROXY}

RUN apk add --no-cache ca-certificates git
ENV CGO_ENABLED=0 GOOS=linux
RUN go install tailscale.com/cmd/derper@${TAILSCALE_VERSION}

FROM alpine:3.22

RUN apk add --no-cache ca-certificates wget \
    && mkdir -p /var/lib/derper/certs

COPY --from=builder /go/bin/derper /usr/local/bin/derper

# The default compose configuration runs as root with only NET_BIND_SERVICE so
# derper can bind the standard 80/443 ports while retaining no other capability.
VOLUME ["/var/lib/derper"]
EXPOSE 80/tcp 443/tcp 3478/udp

ENTRYPOINT ["/usr/local/bin/derper"]
CMD ["-a", ":443", "-http-port", "80", "-stun-port", "3478", "-certmode", "letsencrypt", "-certdir", "/var/lib/derper/certs", "-c", "/var/lib/derper/derper.key"]
