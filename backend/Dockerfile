FROM rust:1-slim as builder
WORKDIR /app
COPY Cargo.toml ./
RUN mkdir src && echo "fn main () {}" > src/main.rs && cargo build --release 
COPY src ./src
RUN touch src/main.rs && cargo build --release

FROM debian:bookworm-slim
WORKDIR /app
COPY --from=builder /app/target/release/axum-mariadb-api /usr/local/bin
CMD ["axum-mariadb-api"]
