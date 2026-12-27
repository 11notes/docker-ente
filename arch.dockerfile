# ╔═════════════════════════════════════════════════════╗
# ║                       SETUP                         ║
# ╚═════════════════════════════════════════════════════╝
# GLOBAL
  ARG APP_UID=1000 \
      APP_GID=1000 \
      APP_GO_VERSION=0.0

# :: FOREIGN IMAGES
  FROM 11notes/distroless AS distroless
  FROM 11notes/distroless:localhealth AS distroless-localhealth
  FROM 11notes/util AS util
  FROM 11notes/util:bin AS util-bin

# ╔═════════════════════════════════════════════════════╗
# ║                       BUILD                         ║
# ╚═════════════════════════════════════════════════════╝
# :: ENTE (SERVER)
  FROM 11notes/go:${APP_GO_VERSION} AS build
  COPY --from=util-bin / /
  ARG APP_VERSION_BUILD \
      BUILD_ROOT=/go/ente/server \
      BUILD_BIN=/museum

  RUN set -ex; \
    eleven git slice https://github.com/ente/ente.git ${APP_VERSION_BUILD} server;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    eleven go patch google.golang.org/grpc v1.79.3 CVE-2026-33186; \
    eleven go patch google.golang.org/api v0.277.0 CVE-2026-33186; \
    go mod tidy;

  # fix no logs on health check
  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    sed -i '/^func Logger(/,/return func(c \*gin.Context) {/ s|return func(c \*gin.Context) {|&\n\t\tif c.Request.URL.Path == "/ping" {\n\t\t\tc.Next()\n\t\t\treturn\n\t\t}|' ./pkg/middleware/request_logger.go; \
    grep -q 'c.Request.URL.Path == "/ping"' ./pkg/middleware/request_logger.go;

  RUN set -ex; \
    # fix configuration path
    cd ${BUILD_ROOT}; \
    sed -i 's|viper.SetConfigFile("configurations/" + environment + ".yaml")|viper.SetConfigFile("/ente/etc/default.yml")|' ./pkg/utils/config/config.go;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    find . -type f \( -name '*.go' -o -name 'go.mod' \) -exec sed -i 's#github.com/ente-io/#github.com/ente/#g' {} +; \
    go mod tidy;

  RUN set -ex; \
    cd ${BUILD_ROOT}; \
    eleven go build ${BUILD_BIN} ./cmd/museum/main.go;

  RUN set -ex; \
    eleven distroless ${BUILD_BIN};

  RUN set -ex; \
    mkdir -p /distroless/opt/ente; \
    mv /distroless/usr/local/bin/${BUILD_BIN} /distroless/opt/ente; \
    mv ${BUILD_ROOT}/configurations /distroless/opt/ente; \
    mv ${BUILD_ROOT}/migrations /distroless/opt/ente; \
    mv ${BUILD_ROOT}/mail-templates /distroless/opt/ente; \
    mv ${BUILD_ROOT}/web-templates /distroless/opt/ente; 

# :: ENTRYPOINT
  FROM 11notes/go:${APP_GO_VERSION} AS entrypoint
  COPY ./build /

  RUN set -ex; \
    cd /go/entrypoint; \
    eleven go build entrypoint main.go; \
    eleven distroless entrypoint;


# :: FILE SYSTEM
  FROM alpine AS file-system
  COPY --from=util / /
  ARG APP_ROOT

  RUN set -ex; \
    eleven mkdir /distroless${APP_ROOT}/{etc};


# ╔═════════════════════════════════════════════════════╗
# ║                       IMAGE                         ║
# ╚═════════════════════════════════════════════════════╝
# :: HEADER
  FROM scratch

  # :: default arguments
    ARG TARGETPLATFORM \
        TARGETOS \
        TARGETARCH \
        TARGETVARIANT \
        APP_IMAGE \
        APP_NAME \
        APP_VERSION \
        APP_ROOT \
        APP_UID \
        APP_GID \
        APP_NO_CACHE

  # :: default environment
    ENV APP_IMAGE=${APP_IMAGE} \
        APP_NAME=${APP_NAME} \
        APP_VERSION=${APP_VERSION} \
        APP_ROOT=${APP_ROOT}

  # :: app specific environment
    ENV GIN_MODE="release" \
        MINIO_ACCESS_KEY="admin" \
        MINIO_BUCKET="ente" \
        POSTGRES_HOST="postgres" \
        POSTGRES_PORT=5432 \
        POSTGRES_DATABASE="postgres" \
        POSTGRES_USER="postgres"

  # :: multi-stage
    COPY --from=distroless / /
    COPY --from=distroless-localhealth / /
    COPY --from=build /distroless/ /
    COPY --from=entrypoint /distroless/ /
    COPY --from=file-system --chown=${APP_UID}:${APP_GID} /distroless/ /
    COPY --chown=${APP_UID}:${APP_GID} ./rootfs/ /

# :: PERSISTENT DATA
  VOLUME ["${APP_ROOT}/etc"]

# :: MONITORING
  HEALTHCHECK --interval=5s --timeout=2s --start-period=5s \
    CMD ["/usr/local/bin/localhealth", "http://127.0.0.1:8080/ping"]

# :: EXECUTE
  USER ${APP_UID}:${APP_GID}
  ENTRYPOINT ["/usr/local/bin/entrypoint"]