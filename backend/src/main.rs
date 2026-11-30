use axum::{
    extract::{Request, State},
    http::{HeaderMap, StatusCode},
    middleware::{self, Next},
    response::Response,
    routing::get,
    Extension, Json, Router,
};
use serde::Serialize;
use sha2::{Digest, Sha256};
use sqlx::{mysql::MySqlPoolOptions, MySqlPool};

#[derive(Clone)]
struct AppState {
    db: MySqlPool,
}

#[derive(Clone, Debug)]
struct AuthenticatedUser {
    user_id: i32,
}

#[derive(Serialize)]
struct SecretData {
    message: String,
    user_id: i32,
}

#[tokio::main]
async fn main () {
    let database_url = std::env::var("DATABASE_URL")
        .expect("DATABASE_URL must be set");

    let pool = MySqlPoolOptions::new()
        .max_connections(5)
        .connect(&database_url)
        .await
        .expect("Failed to connect to MariaDB");

    init_db(&pool).await;

    let state = AppState { db: pool };

    let protected_routes = Router::new()
        .route("/api/secret", get(secret_handler))
        .route_layer(middleware::from_fn_with_state(state.clone(), auth_middleware));

    let app = Router::new()
        .route("/api/health", get(|| async { "OK" }))
        .merge(protected_routes)
        .with_state(state);

    let listener = tokio::net::TcpListener::bind("0.0.0.0:3000").await.unwrap();
    println!("Listening on 0.0.0.0:3000");
    axum::serve(listener, app).await.unwrap();
}

async fn init_db(pool: &MySqlPool) {
    sqlx::query(
        "CREATE TABLE IF NOT EXISTS api_keys (
        id INT AUTO_INCREMENT PRIMARY KEY,
        user_id INT NOT NULL,
        key_hash VARCHAR(64) NOT NULL UNIQUE,
        is_active BOOLEAN NOT NULL DEFAULT TRUE)",)
        .execute(pool)
        .await
        .expect("Failed to create table");

    let demo_hash = hash_api_key("my-secret-k8s-key");
    sqlx::query(
        "INSERT IGNORE INTO api_keys (user_id, key_hash, is_active) VALUES (?, ?, TRUE)",)
        .bind(42)
        .bind(demo_hash)
        .execute(pool)
        .await
        .expect("Failed to seed demo key");
}

async fn auth_middleware(
    State(state): State<AppState>,
    headers: HeaderMap,
    mut request: Request,
    next: Next,
) -> Result<Response, StatusCode> {
    let provided_key = headers.get("x-api-key")
        .and_then(|value| value.to_str().ok())
        .ok_or(StatusCode::UNAUTHORIZED)?;

    let key_hash = hash_api_key(provided_key);

    let record: Option<(i32, )> = sqlx::query_as(
        "SELECT user_id FROM api_keys WHERE key_hash = ? AND is_active = TRUE",
    )
        .bind(key_hash)
        .fetch_optional(&state.db)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;

    match record {
        Some((user_id,)) => {
            request.extensions_mut().insert(AuthenticatedUser {user_id});
            Ok(next.run(request).await)
        }
        None => Err(StatusCode::UNAUTHORIZED),
    }
}

async fn secret_handler(
    Extension(user): Extension<AuthenticatedUser>,
) -> Json<SecretData> {
    Json(SecretData {
        message: "Access granted from MariaDB + Axum on Kubernetes!".to_string(),
        user_id: user.user_id,
    })
}


fn hash_api_key(key: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(key.as_bytes());
    hex::encode(hasher.finalize())
}
