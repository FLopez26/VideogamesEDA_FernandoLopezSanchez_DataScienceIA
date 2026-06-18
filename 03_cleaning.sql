/* ARCHIVO 03: CALIDAD DE DATOS Y CARGA DE LA TABLA DE HECHOS
   ------------------------------------------------------------------
   Contenido:
     1. Comprobaciones generales: localizar duplicados, nulos,
        outliers y formatos invalidos
     2. Limpieza de juegos
     3. Limpieza de reseñas de usuario
     4. Transformación de stg_ventas_raw a ventas
*/

USE videojuegos_db;

/* 1. DIAGNOSTICO INICIAL (solo lectura) */

-- 1.1 Duplicados en juegos: mismo título (ignorando mayusculas y espacios) y misma fecha de lanzamiento.
--     Con ROW_NUMBER() particionando por el titulo normalizado.
SELECT
    juego_id,
    titulo,
    fecha_lanzamiento,
    ROW_NUMBER() OVER (
        PARTITION BY UPPER(TRIM(titulo)), fecha_lanzamiento
        ORDER BY juego_id
    ) AS rn
FROM juegos
ORDER BY UPPER(TRIM(titulo));

-- 1.2 Cuantos juegos tienen valores nulos en columnas criticas
SELECT
    COUNT(*) AS total_juegos,
    SUM(precio_lanzamiento IS NULL) AS n_precio_nulo,
    SUM(nota_critica IS NULL)       AS n_nota_nula
FROM juegos;

-- 1.3 Outliers: nota_critica fuera de límites (0/100) o precio negativo
SELECT juego_id, titulo, precio_lanzamiento, nota_critica
FROM juegos
WHERE nota_critica NOT BETWEEN 0 AND 100
   OR precio_lanzamiento < 0
ORDER BY juego_id;

-- 1.4 Outliers en resenas_usuarios: puntuacion fuera de 0/10 o num_resenas nulo
SELECT
    COUNT(*) AS total_resenas,
    SUM(puntuacion_usuarios NOT BETWEEN 0 AND 10) AS n_puntuacion_fuera_rango,
    SUM(num_resenas IS NULL)                      AS n_num_resenas_nulo
FROM resenas_usuarios;

-- 1.5 Filas de stg_ventas_raw con formatos/valores invalidos
SELECT
    COUNT(*) AS total_filas,
    SUM(unidades_raw NOT REGEXP '^[0-9]+(\\.[0-9]+)?$')        AS n_unidades_invalidas, -- solo digitos, punto decimal opcional
    SUM(fecha_raw NOT REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$')   AS n_fecha_no_iso, -- formato YYYY-MM-DD
    SUM(plataforma_nombre NOT IN (SELECT nombre FROM plataformas))      AS n_plataforma_no_normalizada,
    SUM(region_nombre NOT IN (SELECT nombre_region FROM regiones))      AS n_region_no_normalizada
FROM stg_ventas_raw;


/* 2. LIMPIEZA DE "juegos" */
 
-- Uso transaccion para que si algun paso falla a mitad, todos los cambios se deshagan y la tabla no quede a medias.
START TRANSACTION;
 
-- 2.1 Normalizar espacios en blanco en el título
UPDATE juegos
SET titulo = TRIM(titulo);
 
-- 2.2 Eliminar duplicados: si dos filas comparten titulo normalizado
--     (TRIM + UPPER) y fecha de lanzamiento, se quedan el
--     juego_id mas bajo (el primero insertado) y se borran el resto.
DELETE j FROM juegos j
JOIN (
    SELECT
        juego_id,
        ROW_NUMBER() OVER (
            PARTITION BY UPPER(titulo), fecha_lanzamiento
            ORDER BY juego_id
        ) AS rn
    FROM juegos
) ranked ON j.juego_id = ranked.juego_id
WHERE ranked.rn > 1;
 
-- 2.3 Outliers de nota_critica (> 100 o < 0):
--     Se van a marcar como NULL para mas tarde rellenarlo con valores representativos
UPDATE juegos
SET nota_critica = NULL
WHERE nota_critica NOT BETWEEN 0 AND 100;
 
-- 2.4 nota_critica NULL (originales + outliers reconvertidos en 2.3)
--     se rellena con la media del genero del propio juego
UPDATE juegos j
JOIN (
    SELECT genero_id, ROUND(AVG(nota_critica), 1) AS media_genero
    FROM juegos
    WHERE nota_critica IS NOT NULL
    GROUP BY genero_id
) medias ON j.genero_id = medias.genero_id
SET j.nota_critica = medias.media_genero
WHERE j.nota_critica IS NULL;
 
-- 2.5 precio_lanzamiento negativo:
--     tomamos el valor absoluto ya que si esta negativo es un error común al insertar el dato
UPDATE juegos
SET precio_lanzamiento = ABS(precio_lanzamiento)
WHERE precio_lanzamiento < 0;
 
-- 2.6 precio_lanzamiento NULL se rellena con el precio_lanzamiento
--     Uso doble subquery (derived table) porque MySQL no permite
--     hacer SELECT y UPDATE sobre la misma tabla en la misma query.
UPDATE juegos j
JOIN (
    SELECT genero_id, precio_lanzamiento
    FROM (
        SELECT
            genero_id,
            precio_lanzamiento,
            COUNT(*) AS frecuencia,
            ROW_NUMBER() OVER (
                PARTITION BY genero_id
                ORDER BY COUNT(*) DESC, precio_lanzamiento DESC
            ) AS rn
        FROM juegos
        WHERE precio_lanzamiento IS NOT NULL
        GROUP BY genero_id, precio_lanzamiento
    ) ranked
    WHERE ranked.rn = 1
) precio_por_genero ON precio_por_genero.genero_id = j.genero_id
SET j.precio_lanzamiento = precio_por_genero.precio_lanzamiento
WHERE j.precio_lanzamiento IS NULL;
 
COMMIT;

-- 2.7 Ahora que los datos cumplen las reglas de negocio, blindamos
--     la tabla con CHECK constraints definitivos.
ALTER TABLE juegos
    ADD CONSTRAINT chk_juegos_precio CHECK (precio_lanzamiento >= 0),
    ADD CONSTRAINT chk_juegos_nota   CHECK (nota_critica BETWEEN 0 AND 100);

-- 2.8 Verificacion: la tabla auditoria_precios deberia recoger un
--     registro por cada UPDATE de precio_lanzamiento realizado en
--     2.5 y 2.6 gracias al trigger trg_juegos_au_precio definido en
--     01_schema.sql (decenas de filas, una por juego corregido).
SELECT COUNT(*) AS n_cambios_de_precio_auditados
FROM auditoria_precios;

SELECT a.auditoria_id, j.titulo, a.precio_anterior, a.precio_nuevo, a.fecha_cambio
FROM auditoria_precios a
JOIN juegos j ON j.juego_id = a.juego_id
ORDER BY a.auditoria_id
LIMIT 20;


/* 3. LIMPIEZA DE "resenas_usuarios" */

START TRANSACTION;

-- 3.1 puntuacion_usuarios > 10 lo considero error de medición
--     ya que podría estar añadido pensando en que la nota es de 0-100, lo divido entre 10
UPDATE resenas_usuarios
SET puntuacion_usuarios = puntuacion_usuarios / 10
WHERE puntuacion_usuarios > 10;

-- 3.2 num_resenas NULL = 0 (no hay constancia de resenas todavia)
UPDATE resenas_usuarios
SET num_resenas = 0
WHERE num_resenas IS NULL;

COMMIT;

-- 3.3 CHECK constraint definitivo una vez corregidos los valores
ALTER TABLE resenas_usuarios
    ADD CONSTRAINT chk_resenas_puntuacion CHECK (puntuacion_usuarios BETWEEN 0 AND 10),
    ADD CONSTRAINT chk_resenas_num CHECK (num_resenas >= 0);


/* 4. TRANSFORMACION stg_ventas_raw a ventas
   ------------------------------------------------------------------
   - Normalizar nombres de plataforma y region 
   - Convertir fechas en 3 formatos distintos a DATE con
     STR_TO_DATE + CASE segun el patron detectado con REGEXP.
   - CAST de unidades y precio a tipos numericos.
   - Descartar filas con unidades invalidas (negativas o 'N/A').
*/

START TRANSACTION;

INSERT INTO ventas (juego_id, plataforma_id, region_id, anio, unidades_vendidas, precio_medio, fecha_registro)
SELECT
    j.juego_id,
    p.plataforma_id,
    r.region_id,
    CAST(s.anio_raw AS UNSIGNED)            AS anio,
    CAST(s.unidades_raw AS DECIMAL(10,2))   AS unidades_vendidas,
    CAST(s.precio_raw AS DECIMAL(6,2))      AS precio_medio,
    CASE
        WHEN s.fecha_raw REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' -- formato ISO: YYYY-MM-DD
            THEN STR_TO_DATE(s.fecha_raw, '%Y-%m-%d')
        WHEN s.fecha_raw REGEXP '^[0-9]{2}/[0-9]{2}/[0-9]{4}$' -- formato europeo: DD/MM/YYYY
            THEN STR_TO_DATE(s.fecha_raw, '%d/%m/%Y')
        WHEN s.fecha_raw REGEXP '^[0-9]{4}\\.[0-9]{2}\\.[0-9]{2}$' -- formato con puntos: YYYY.MM.DD
            THEN STR_TO_DATE(s.fecha_raw, '%Y.%m.%d')
        ELSE NULL
    END AS fecha_registro
FROM stg_ventas_raw s
-- Cruce con juegos normalizando con TRIM y UPPER
JOIN juegos j
    ON UPPER(TRIM(j.titulo)) = UPPER(TRIM(s.titulo_juego))
-- Cruce con plataformas: nombre exacto o sinonimos conocidos
JOIN plataformas p
    ON UPPER(TRIM(p.nombre)) = UPPER(TRIM(s.plataforma_nombre))
    OR (LOWER(TRIM(s.plataforma_nombre)) = 'pc'             AND p.nombre = 'PC')
    OR (LOWER(TRIM(s.plataforma_nombre)) = 'switch'         AND p.nombre = 'Nintendo Switch')
    OR (LOWER(TRIM(s.plataforma_nombre)) = 'playstation 5'  AND p.nombre = 'PS5')
-- Cruce con regiones: nombre exacto o variantes usando otra vez TRIM y UPPER o en el caso concreto de norteamérica con la tilde
JOIN regiones r
    ON UPPER(TRIM(r.nombre_region)) = UPPER(TRIM(s.region_nombre))
    OR (LOWER(TRIM(s.region_nombre)) = 'norteamerica' AND r.nombre_region = 'Norteamérica')
WHERE
    -- unidades_raw debe ser numerico y no negativo (descarta '-1.0' y 'N/A')
    s.unidades_raw REGEXP '^[0-9]+(\\.[0-9]+)?$'
    -- la fecha debe haberse podido parsear con alguno de los 3 formatos
    AND (
        s.fecha_raw REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        OR s.fecha_raw REGEXP '^[0-9]{2}/[0-9]{2}/[0-9]{4}$'
        OR s.fecha_raw REGEXP '^[0-9]{4}\\.[0-9]{2}\\.[0-9]{2}$'
    );

COMMIT;

-- 4.1 Resumen de filas de staging que no se han cargado en ventas y el motivo
SELECT
    CASE
        WHEN s.unidades_raw NOT REGEXP '^[0-9]+(\\.[0-9]+)?$' THEN 'unidades_vendidas invalidas'
        WHEN NOT (
            s.fecha_raw REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
            OR s.fecha_raw REGEXP '^[0-9]{2}/[0-9]{2}/[0-9]{4}$'
            OR s.fecha_raw REGEXP '^[0-9]{4}\\.[0-9]{2}\\.[0-9]{2}$'
        ) THEN 'formato de fecha no reconocido'
        ELSE 'cargada correctamente'
    END AS estado,
    COUNT(*) AS n_filas
FROM stg_ventas_raw s
GROUP BY estado;

-- 4.2 Comprobacion final: numero de filas cargadas en ventas vs.
--     numero total de filas en staging
SELECT
    (SELECT COUNT(*) FROM stg_ventas_raw) AS filas_staging,
    (SELECT COUNT(*) FROM ventas)         AS filas_cargadas_en_ventas;

