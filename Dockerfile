# syntax=docker/dockerfile:1
#
# Two ways to build this image:
#
#   1. Self-contained (local dev):  docker build -t sampleapp .
#      Restores, builds and publishes inside the SDK image (target: final).
#
#   2. CI (Azure Pipelines):        docker build --target prebuilt ...
#      Packages the `dotnet publish` output the Build stage already produced and
#      published as a pipeline artifact, so the binaries that were tested are
#      exactly the binaries that ship.

ARG DOTNET_VERSION=10.0

# ---------- runtime base ----------
# Chiseled Ubuntu image: no shell, no package manager, non-root by default,
# ~100MB smaller attack surface than the full aspnet image.
FROM mcr.microsoft.com/dotnet/aspnet:${DOTNET_VERSION}-noble-chiseled AS base
WORKDIR /app
EXPOSE 8080
ENV ASPNETCORE_HTTP_PORTS=8080 \
    DOTNET_RUNNING_IN_CONTAINER=true \
    DOTNET_gcServer=0
USER $APP_UID

# ---------- build (only used by the self-contained path) ----------
FROM mcr.microsoft.com/dotnet/sdk:${DOTNET_VERSION} AS build
ARG VERSION=0.0.0-local
WORKDIR /src
# Copy project files first so the restore layer is cached when only code changes.
COPY src/SampleApp.Api/SampleApp.Api.csproj src/SampleApp.Api/
RUN dotnet restore src/SampleApp.Api/SampleApp.Api.csproj
COPY src/ src/
RUN dotnet publish src/SampleApp.Api/SampleApp.Api.csproj \
      -c Release -o /app/publish --no-restore \
      /p:UseAppHost=false /p:InformationalVersion=${VERSION}

# ---------- metadata shared by both final images ----------
FROM base AS labelled
ARG VERSION=0.0.0-local
ARG COMMIT=unknown
ARG BUILD_DATE=unknown
LABEL org.opencontainers.image.title="sampleapp" \
      org.opencontainers.image.description=".NET 10 sample API for the Significa DevOps assessment" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${COMMIT}" \
      org.opencontainers.image.created="${BUILD_DATE}"
ENV APP_VERSION=${VERSION} \
    APP_COMMIT=${COMMIT}

# ---------- CI target: package pre-built pipeline artifact ----------
FROM labelled AS prebuilt
COPY --chown=$APP_UID publish/ .
ENTRYPOINT ["dotnet", "SampleApp.Api.dll"]

# ---------- default target: self-contained build ----------
FROM labelled AS final
COPY --from=build --chown=$APP_UID /app/publish .
ENTRYPOINT ["dotnet", "SampleApp.Api.dll"]
