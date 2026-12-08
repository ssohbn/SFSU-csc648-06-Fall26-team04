# go-sqlite3 needs cgo, so build on debian with gcc and run on distroless,
# which has glibc but no shell and runs as the nonroot user
FROM golang:1.26-trixie AS build
WORKDIR /src
COPY app/go.mod app/go.sum ./
# Keep the compiled Cgo dependencies in a layer that CI can restore.
RUN go mod download && CGO_ENABLED=1 go build -trimpath github.com/mattn/go-sqlite3 golang.org/x/crypto/bcrypt
COPY app/ ./
RUN CGO_ENABLED=1 go build -trimpath -ldflags="-s -w" -o /out/site . && mkdir /out/data

FROM gcr.io/distroless/base-debian13:nonroot
COPY --from=build /out/site /app/site
# a new docker volume copies this owner, so the app can write its database there
COPY --from=build --chown=65532:65532 /out/data /data
ENV DB_PATH=/data/studysync.sqlite3
ENTRYPOINT ["/app/site"]
