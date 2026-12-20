FROM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
COPY relay/ relay/
COPY cmd/relay/ cmd/relay/
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /relay ./cmd/relay
FROM scratch
COPY --from=build /relay /relay
USER 65532:65532
ENTRYPOINT ["/relay"]
