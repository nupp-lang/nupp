//! The server fixture's HTTP/1.1 service on tokio and hyper.
//!
//!     gates-server [--port PORT]
//!
//! Listens on 127.0.0.1 only, on PORT or an ephemeral port, prints
//! `listening PORT` and serves until it is stopped. It answers every request
//! with the same bytes as the Nupp side (`../nupp/src/server.nupp`): `POST
//! /update` takes `{"key": STRING, "delta": INTEGER}`, adds the delta to the
//! key's count in an in-memory map and answers
//! `{"key":KEY,"value":COUNT,"size":KEYS}`. One thread serves every
//! connection, as the Nupp side does.

use std::cell::RefCell;
use std::collections::HashMap;
use std::convert::Infallible;
use std::io::Write;
use std::rc::Rc;

use http_body_util::{BodyExt, Full};
use hyper::body::{Bytes, Incoming};
use hyper::header::{CONTENT_LENGTH, CONTENT_TYPE, HeaderValue};
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use serde::{Deserialize, Serialize};
use tokio::net::TcpListener;

#[derive(Deserialize)]
struct Update {
    key: String,
    delta: i64,
}

#[derive(Serialize)]
struct Count<'a> {
    key: &'a str,
    value: i64,
    size: usize,
}

type Counts = Rc<RefCell<HashMap<String, i64>>>;

fn reply(status: StatusCode, body: Vec<u8>) -> Response<Full<Bytes>> {
    let length = body.len();
    let mut response = Response::new(Full::new(Bytes::from(body)));
    *response.status_mut() = status;
    let headers = response.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static("application/json"));
    headers.insert(CONTENT_LENGTH, HeaderValue::from(length));
    response
}

fn answer(counts: &Counts, method: &Method, path: &str, body: &[u8]) -> Response<Full<Bytes>> {
    if method != Method::POST || path != "/update" {
        return reply(StatusCode::NOT_FOUND, br#"{"error":"not found"}"#.to_vec());
    }
    let Ok(update) = serde_json::from_slice::<Update>(body) else {
        return reply(StatusCode::BAD_REQUEST, br#"{"error":"bad request"}"#.to_vec());
    };
    let mut counts = counts.borrow_mut();
    let value = {
        let entry = counts.entry(update.key.clone()).or_insert(0);
        *entry += update.delta;
        *entry
    };
    let count = Count { key: &update.key, value, size: counts.len() };
    reply(StatusCode::OK, serde_json::to_vec(&count).expect("a count serializes"))
}

async fn handle(counts: Counts, request: Request<Incoming>) -> Result<Response<Full<Bytes>>, Infallible> {
    let method = request.method().clone();
    let path = request.uri().path().to_owned();
    let body = match request.into_body().collect().await {
        Ok(collected) => collected.to_bytes(),
        Err(_) => return Ok(reply(StatusCode::BAD_REQUEST, br#"{"error":"bad request"}"#.to_vec())),
    };
    Ok(answer(&counts, &method, &path, &body))
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let args: Vec<String> = std::env::args().collect();
    let port: u16 = match args.get(1).map(String::as_str) {
        Some("--port") => args.get(2).and_then(|port| port.parse().ok()).expect("--port takes a port number"),
        _ => 0,
    };
    let listener = TcpListener::bind(("127.0.0.1", port)).await.expect("bind 127.0.0.1");
    let mut stdout = std::io::stdout();
    writeln!(stdout, "listening {}", listener.local_addr().expect("a bound address").port()).expect("stdout");
    stdout.flush().expect("stdout");

    let counts: Counts = Rc::new(RefCell::new(HashMap::new()));
    let local = tokio::task::LocalSet::new();
    local
        .run_until(async move {
            loop {
                let Ok((stream, _)) = listener.accept().await else { continue };
                let _ = stream.set_nodelay(true);
                let counts = counts.clone();
                tokio::task::spawn_local(async move {
                    let service = service_fn(move |request| handle(counts.clone(), request));
                    let _ = http1::Builder::new()
                        .auto_date_header(false)
                        .serve_connection(TokioIo::new(stream), service)
                        .await;
                });
            }
        })
        .await;
}
