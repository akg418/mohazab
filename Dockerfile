FROM golang:1.27-alpine AS build
WORKDIR /src
COPY packages/go .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /mohazab ./cmd/mohazab

FROM scratch
COPY --from=build /mohazab /mohazab
USER 65534
EXPOSE 8080
ENTRYPOINT ["/mohazab"]
CMD ["serve"]
