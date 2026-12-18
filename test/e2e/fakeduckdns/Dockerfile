FROM golang:1.27.5-alpine3.24 AS build
WORKDIR /src
COPY main.go .
RUN CGO_ENABLED=0 go build -o /fakeduckdns main.go

FROM scratch
COPY --from=build /fakeduckdns /fakeduckdns
USER 65532:65532
ENTRYPOINT ["/fakeduckdns"]
