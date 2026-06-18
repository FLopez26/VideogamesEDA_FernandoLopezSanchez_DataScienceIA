/* PROYECTO: Industria del Videojuego
   ARCHIVO 01: ESQUEMA 
   --------------------------------------------------------
     1. Creacion de la base de datos
     2. Tablas de dimensión
     3. Tabla de hechos (ventas)
     4. Tabla de reseñas (granularidad juego x plataforma)
     5. Tabla y trigger de auditoria
     6. Índices
     7. Función
*/

DROP DATABASE IF EXISTS videojuegos_db;
CREATE DATABASE videojuegos_db;

USE videojuegos_db;

/* 2. TABLAS DE DIMENSION */

-- 2.1 géneros: catélogo de géneros de videojuego
DROP TABLE IF EXISTS generos;
CREATE TABLE generos (
    genero_id      INT AUTO_INCREMENT PRIMARY KEY,
    nombre_genero  VARCHAR(50) NOT NULL UNIQUE
);

-- 2.2 desarrolladoras: estudios que desarrollan los juegos
DROP TABLE IF EXISTS desarrolladoras;
CREATE TABLE desarrolladoras (
    desarrolladora_id INT AUTO_INCREMENT PRIMARY KEY,
    nombre            VARCHAR(100) NOT NULL UNIQUE,
    pais              VARCHAR(60),
    fecha_fundacion   DATE
);

-- 2.3 editoras: empresas que publican/financian los juegos
DROP TABLE IF EXISTS editoras;
CREATE TABLE editoras (
    editora_id              INT AUTO_INCREMENT PRIMARY KEY,
    nombre                  VARCHAR(100) NOT NULL UNIQUE,
    pais                    VARCHAR(60),
    -- presupuesto medio anual estimado en MILLONES de USD
    presupuesto_anual_millones DECIMAL(10,2)
);

-- 2.4 plataformas: consolas / PC sobre las que se vende cada juego
DROP TABLE IF EXISTS plataformas;
CREATE TABLE plataformas (
    plataforma_id     INT AUTO_INCREMENT PRIMARY KEY,
    nombre            VARCHAR(50) NOT NULL UNIQUE,
    fabricante        VARCHAR(50),
    fecha_lanzamiento DATE NULL,
    generacion        TINYINT NULL
);

-- 2.5 regiones: zonas geograficas de venta
DROP TABLE IF EXISTS regiones;
CREATE TABLE regiones (
    region_id     INT AUTO_INCREMENT PRIMARY KEY,
    nombre_region VARCHAR(50) NOT NULL UNIQUE,
    continente    VARCHAR(50)
);

-- 2.6 juegos: catalogo de titulos (dimension principal)
DROP TABLE IF EXISTS juegos;
CREATE TABLE juegos (
    juego_id           INT AUTO_INCREMENT PRIMARY KEY,
    titulo             VARCHAR(150) NOT NULL,
    desarrolladora_id  INT NOT NULL,
    editora_id         INT NOT NULL,
    genero_id          INT NOT NULL,
    fecha_lanzamiento  DATE NOT NULL,
    -- precio de salida en USD. Nullable: puede llegar sucio/ausente
    precio_lanzamiento DECIMAL(6,2) NULL,
    -- nota de la critica, escala 0-100. Nullable
    nota_critica       DECIMAL(5,1) NULL,
    clasificacion_edad VARCHAR(10) NOT NULL DEFAULT 'PEGI 18',
    CONSTRAINT fk_juegos_desarrolladora
        FOREIGN KEY (desarrolladora_id) REFERENCES desarrolladoras(desarrolladora_id),
    CONSTRAINT fk_juegos_editora
        FOREIGN KEY (editora_id) REFERENCES editoras(editora_id),
    CONSTRAINT fk_juegos_genero
        FOREIGN KEY (genero_id) REFERENCES generos(genero_id)
);

/* 3. TABLA DE HECHOS: ventas
   ------------------------------------------------------------------
   1 fila = unidades vendidas de 1 juego, en 1 plataforma, 1 region, durante 1 anio.
   Esta tabla se rellena en 03_cleaning.sql, a partir de una tabla staging (stg_ventas_raw) cargada en 02_data.sql.
   Aqui si puedo exigir CHECK desde el inicio, los datos que entran ya han pasado el proceso de limpieza.
*/
DROP TABLE IF EXISTS ventas;
CREATE TABLE ventas (
    venta_id          INT AUTO_INCREMENT PRIMARY KEY,
    juego_id          INT NOT NULL,
    plataforma_id     INT NOT NULL,
    region_id         INT NOT NULL,
    anio              SMALLINT NOT NULL,
    -- unidades vendidas, expresadas en MILLONES de copias
    unidades_vendidas DECIMAL(10,2) NOT NULL,
    -- precio medio de venta efectivo en USD (puede diferir del de salida por descuentos/ofertas)
    precio_medio      DECIMAL(6,2) NOT NULL,
    fecha_registro    DATE NOT NULL,
    CONSTRAINT fk_ventas_juego
        FOREIGN KEY (juego_id) REFERENCES juegos(juego_id),
    CONSTRAINT fk_ventas_plataforma
        FOREIGN KEY (plataforma_id) REFERENCES plataformas(plataforma_id),
    CONSTRAINT fk_ventas_region
        FOREIGN KEY (region_id) REFERENCES regiones(region_id),
    CONSTRAINT chk_ventas_unidades CHECK (unidades_vendidas >= 0),
    CONSTRAINT chk_ventas_precio CHECK (precio_medio >= 0),
    CONSTRAINT chk_ventas_anio CHECK (anio BETWEEN 1980 AND 2030)
);

/* 4. RESEÑAS DE USUARIOS (granularidad juego x plataforma) */
DROP TABLE IF EXISTS resenas_usuarios;
CREATE TABLE resenas_usuarios (
    resena_id           INT AUTO_INCREMENT PRIMARY KEY,
    juego_id            INT NOT NULL,
    plataforma_id       INT NOT NULL,
    -- puntuacion media de los usuarios, escala 0-10. Nullable
    puntuacion_usuarios DECIMAL(3,1) NULL,
    num_resenas         INT NULL,
    fecha_actualizacion DATE NOT NULL,
    CONSTRAINT fk_resenas_juego
        FOREIGN KEY (juego_id) REFERENCES juegos(juego_id),
    CONSTRAINT fk_resenas_plataforma
        FOREIGN KEY (plataforma_id) REFERENCES plataformas(plataforma_id),
    CONSTRAINT uq_resena_juego_plataforma UNIQUE (juego_id, plataforma_id)
);

/* 5. AUDITORIA DE CAMBIOS DE PRECIO
   ------------------------------------------------------------------
   Cada vez que se actualiza el precio de lanzamiento de un juego
   (por ejemplo, durante la limpieza de datos), se deja constancia
   automatica de quien y cuando hizo el cambio y de los valores
   antiguo/nuevo.
*/
DROP TABLE IF EXISTS auditoria_precios;
CREATE TABLE auditoria_precios (
    auditoria_id    BIGINT AUTO_INCREMENT PRIMARY KEY,
    juego_id        INT NOT NULL,
    precio_anterior DECIMAL(6,2) NULL,
    precio_nuevo    DECIMAL(6,2) NULL,
    modificado_por  VARCHAR(100) NOT NULL,
    fecha_cambio    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_auditoria_juego
        FOREIGN KEY (juego_id) REFERENCES juegos(juego_id)
);

DELIMITER $$

DROP TRIGGER IF EXISTS trg_juegos_au_precio$$
CREATE TRIGGER trg_juegos_au_precio
AFTER UPDATE ON juegos
FOR EACH ROW
BEGIN
    -- <=> es la comparacion NULL-safe de MySQL: evita registrar cambios falsos cuando ambos valores son NULL.
    IF NOT (OLD.precio_lanzamiento <=> NEW.precio_lanzamiento) THEN
        INSERT INTO auditoria_precios (juego_id, precio_anterior, precio_nuevo, modificado_por)
        VALUES (NEW.juego_id, OLD.precio_lanzamiento, NEW.precio_lanzamiento, CURRENT_USER());
    END IF;
END$$

DELIMITER ;

/* 6. INDICES
   ------------------------------------------------------------------
   - idx_juegos_fecha_lanzamiento:
       Las preguntas posteriores agrupan/filtran muy a menudo por
       año/fecha de lanzamiento).
       Este indice acelera esos filtros y ORDER BY sobre fecha_lanzamiento 
       sin tener que hacer un escaneo completo de la tabla juegos.

   - idx_ventas_juego_anio:
       La tabla de hechos se consulta casi siempre agrupando por
       juego (para calcular ingresos totales con la funcion
       fn_ingresos_estimados) y/o filtrando por año para analizar
       tendencias. Un indice compuesto (juego_id, anio) cubre ambos
       casos y favorece los JOIN con la tabla juegos.
*/
CREATE INDEX idx_juegos_fecha_lanzamiento ON juegos(fecha_lanzamiento);
CREATE INDEX idx_ventas_juego_anio ON ventas(juego_id, anio);

/* 7. FUNCION: fn_ingresos_estimados
   ------------------------------------------------------------------
   Devuelve los ingresos estimados (en MILLONES de USD) de un juego,
   sumando para todas sus ventas (unidades_vendidas * precio_medio).
   Si el juego no tiene ventas registradas devuelve 0.00 en lugar de
   NULL, para que sea mas comodo de usar en agregaciones y rankings.
*/
DELIMITER $$

DROP FUNCTION IF EXISTS fn_ingresos_estimados$$
CREATE FUNCTION fn_ingresos_estimados(p_juego_id INT)
RETURNS DECIMAL(14,2)
DETERMINISTIC
READS SQL DATA
BEGIN
    DECLARE v_ingresos DECIMAL(14,2);

    SELECT COALESCE(SUM(unidades_vendidas * precio_medio), 0)
    INTO v_ingresos
    FROM ventas
    WHERE juego_id = p_juego_id;

    RETURN v_ingresos;
END$$

DELIMITER ;
