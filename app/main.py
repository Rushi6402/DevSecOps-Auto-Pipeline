from fastapi import FastAPI, Response
from prometheus_client import Counter, generate_latest, CONTENT_TYPE_LATEST
import os

app = FastAPI(title="Zero-Trust Demo Service")

REQUEST_COUNT = Counter(
    "http_requests_total",
    "Total HTTP requests",
    ["method", "endpoint", "status"]
)

@app.get("/health")
def health_check():
    REQUEST_COUNT.labels(method="GET", endpoint="/health", status="200").inc()
    return {"status": "healthy", "version": os.getenv("APP_VERSION", "1.0.0")}

@app.get("/api/data")
def get_data():
    # Toggle SIMULATE_ERROR=true to test Argo Rollouts automated rollback
    if os.getenv("SIMULATE_ERROR", "false").lower() == "true":
        REQUEST_COUNT.labels(method="GET", endpoint="/api/data", status="500").inc()
        return Response(content='{"error": "simulated failure"}', status_code=500)
    
    REQUEST_COUNT.labels(method="GET", endpoint="/api/data", status="200").inc()
    return {"message": "Verified workload running in zero-trust cluster"}

@app.get("/metrics")
def metrics():
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)
# ci trigger
# ci trigger
# ci trigger
# ci trigger
# ci trigger
# ci trigger
