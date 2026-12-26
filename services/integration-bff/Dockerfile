FROM golang:1.24-bookworm AS builder

WORKDIR /src

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/bff ./cmd/bff \
 && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o /out/maintenance ./cmd/maintenance

FROM gcr.io/distroless/static-debian12:nonroot

COPY --from=builder /out/bff /bff
COPY --from=builder /out/maintenance /maintenance

USER nonroot:nonroot
EXPOSE 8080

ENTRYPOINT ["/bff"]
