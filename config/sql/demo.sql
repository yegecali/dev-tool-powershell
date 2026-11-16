-- Script de ejemplo para la base "demo" (accion Init).
CREATE TABLE IF NOT EXISTS cliente (
    id        BIGINT AUTO_INCREMENT PRIMARY KEY,
    nombre    VARCHAR(120) NOT NULL,
    email     VARCHAR(160) UNIQUE,
    creado_en TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

MERGE INTO cliente (id, nombre, email) KEY (id) VALUES
    (1, 'Ana Torres', 'ana@example.com'),
    (2, 'Luis Rojas', 'luis@example.com');
