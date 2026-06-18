/* ARCHIVO 04: EDA Y CONSULTAS DE NEGOCIO
   ------------------------------------------------------------------
   Se ejecuta despues de 03_cleaning.sql, con ventas ya cargada y limpia.

   Preguntas de negocio que se responden:
     P1. ¿En que género + plataforma deberia invertir la editora?
     P2. ¿Que juegos tienen desajuste entre crítica y mercado?
     P3. ¿Con que editoras priorizar acuerdos o exclusivas?

   Contenido:
     0. Vistas de negocio
     1. EDA descriptivo
     2. P1: género + plataforma (3 consultas)
     3. P2: crítica vs mercado (3 consultas)
     4. P3: editoras (3 consultas)
*/

USE videojuegos_db;

/* 0. VISTAS DE NEGOCIO */

-- 0.1 vw_rendimiento_genero_plataforma
-- Una fila por combinación género x plataforma con sus ventas, ingresos y nota media.
-- Es la base de todas las consultas de P1.
DROP VIEW IF EXISTS vw_rendimiento_genero_plataforma;
CREATE VIEW vw_rendimiento_genero_plataforma AS
SELECT
    g.nombre_genero AS genero,
    p.nombre AS plataforma,
    COUNT(DISTINCT v.juego_id) AS n_juegos,
    ROUND(SUM(v.unidades_vendidas), 2) AS unidades_millones,
    ROUND(SUM(v.unidades_vendidas * v.precio_medio), 2) AS ingresos_millones_usd,
    ROUND(AVG(j.nota_critica), 1) AS nota_critica_media
FROM ventas v
INNER JOIN juegos j      ON j.juego_id      = v.juego_id
INNER JOIN generos g     ON g.genero_id     = j.genero_id
INNER JOIN plataformas p ON p.plataforma_id = v.plataforma_id
GROUP BY g.nombre_genero, p.nombre;


-- 0.2 vw_calidad_vs_mercado
-- Una fila por juego con su nota de crítica, valoracion de usuarios e ingresos estimados.
-- Usa INNER JOIN con generos y LEFT JOIN con resenas (para incluir juegos sin reseñas todavía).
-- Es la base de las consultas de P2.
DROP VIEW IF EXISTS vw_calidad_vs_mercado;
CREATE VIEW vw_calidad_vs_mercado AS
SELECT
    j.juego_id,
    j.titulo,
    g.nombre_genero AS genero,
    j.nota_critica,
    ru.puntuacion_usuarios_media,
    ru.n_resenas_total,
    fn_ingresos_estimados(j.juego_id) AS ingresos_millones_usd
FROM juegos j
INNER JOIN generos g ON g.genero_id = j.genero_id
LEFT JOIN (  -- Esta subquery es necesaria porque en la tabla reseñas tiene mas de una fila por juego
    SELECT
        juego_id,
        ROUND(AVG(puntuacion_usuarios), 1) AS puntuacion_usuarios_media,
        SUM(num_resenas) AS n_resenas_total
    FROM resenas_usuarios
    GROUP BY juego_id
) ru ON ru.juego_id = j.juego_id;


-- 0.3 vw_rendimiento_editoras
-- Una fila por editora con su número de juegos, nota media e ingresos totales.
-- Uso la función fn_ingresos_estimados para calcular los ingresos de cada juego.
-- Es la base de las consultas de P3.
DROP VIEW IF EXISTS vw_rendimiento_editoras;
CREATE VIEW vw_rendimiento_editoras AS
SELECT
    e.editora_id,
    e.nombre AS editora,
    COUNT(DISTINCT j.juego_id) AS n_juegos,
    ROUND(AVG(j.nota_critica), 1) AS nota_critica_media,
    ROUND(SUM(fn_ingresos_estimados(j.juego_id)), 2) AS ingresos_totales_millones_usd
FROM juegos j
INNER JOIN editoras e ON e.editora_id = j.editora_id
GROUP BY e.editora_id, e.nombre;


/* 1. EDA — ANALISIS DESCRIPTIVO */

-- 1.1 Resumen global: cuantos juegos, ventas y en que rango de años
-- Subqueries para devolver todo en una sola fila
SELECT
    (SELECT COUNT(*) FROM juegos) AS n_juegos_catalogo,
    (SELECT COUNT(*) FROM ventas) AS n_registros_venta,
    (SELECT COUNT(DISTINCT juego_id) FROM ventas) AS juegos_con_ventas,
    (SELECT ROUND(SUM(unidades_vendidas), 2) FROM ventas) AS unidades_totales_millones,
    (SELECT ROUND(SUM(unidades_vendidas * precio_medio), 2) FROM ventas) AS ingresos_totales_millones_usd,
    (SELECT YEAR(MIN(fecha_lanzamiento)) FROM juegos) AS primer_anio,
    (SELECT YEAR(MAX(fecha_lanzamiento)) FROM juegos) AS ultimo_anio;


-- 1.2 Distribucion del catalogo por género
-- LEFT JOIN para que aparezcan generos aunque no tengan juegos asignados
-- Esto nos sirve para ver que juegos tienen poca representación o cuales de ellos tienen notas muy distintas
SELECT
    g.nombre_genero,
    COUNT(j.juego_id) AS n_juegos,
    ROUND(AVG(j.nota_critica), 1) AS nota_critica_media,
    ROUND(MIN(j.nota_critica), 1) AS nota_minima,
    ROUND(MAX(j.nota_critica), 1) AS nota_maxima,
    ROUND(AVG(j.precio_lanzamiento), 2) AS precio_medio_lanzamiento
FROM generos g
LEFT JOIN juegos j ON j.genero_id = g.genero_id
GROUP BY g.nombre_genero
ORDER BY n_juegos DESC;


-- 1.3 Evolucion de ventas e ingresos por año
-- Podemos ver si el mercardo esta creciendo o descendiendo año a año
SELECT
    anio,
    COUNT(*) AS n_registros_venta,
    COUNT(DISTINCT juego_id) AS juegos_distintos,
    ROUND(SUM(unidades_vendidas), 2) AS unidades_millones,
    ROUND(SUM(unidades_vendidas * precio_medio), 2) AS ingresos_millones_usd,
    ROUND(AVG(precio_medio), 2) AS precio_medio_venta
FROM ventas
GROUP BY anio
ORDER BY anio;


/* 2. P1 — ¿EN QUE GENERO + PLATAFORMA INVERTIR? */

-- 2.1 Plataforma con mas ingresos dentro de cada genero
-- Uso RANK() OVER (PARTITION BY genero) para numerar plataformas por ingresos dentro de cada género
-- La plataforma con ranking 1 en un género rentable es la recomendacion de lanzamiento
SELECT
    genero,
    plataforma,
    n_juegos,
    unidades_millones,
    ingresos_millones_usd,
    nota_critica_media,
    RANK() OVER (
        PARTITION BY genero
        ORDER BY ingresos_millones_usd DESC
    ) AS ranking_plataforma_en_genero
FROM vw_rendimiento_genero_plataforma
ORDER BY genero, ranking_plataforma_en_genero;


-- 2.2 Peso porcentual de cada genero sobre el total de ingresos del mercado
-- Para esta query uso dos tablas temporales:
--   ingresos_genero: agrupa ingresos por genero
--   total_mercado: suma el total global en una sola fila
--   SELECT final: divide con CROSS JOIN para obtener el porcentaje
-- Estos datos nos ayudan a ver que género es el que se debe priorizar
WITH ingresos_genero AS (
    SELECT
        genero,
        SUM(ingresos_millones_usd) AS ingresos_genero,
        SUM(unidades_millones) AS unidades_genero
    FROM vw_rendimiento_genero_plataforma
    GROUP BY genero
),
total_mercado AS (
    SELECT SUM(ingresos_genero) AS total
    FROM ingresos_genero
)
SELECT
    ig.genero,
    ig.unidades_genero AS unidades_millones,
    ROUND(ig.ingresos_genero, 2) AS ingresos_millones_usd,
    ROUND(100.0 * ig.ingresos_genero / tm.total, 1) AS pct_sobre_total_mercado
FROM ingresos_genero ig
CROSS JOIN total_mercado tm
ORDER BY pct_sobre_total_mercado DESC;


-- 2.3 Generos cuyo ingreso medio por juego supera la media global
-- Usando una subquery en HAVING para comparar contra la media global
-- El objetivo es filtrar los géneros con mejor retorno por titulo lanzado
SELECT
    genero,
    SUM(n_juegos) AS n_juegos,
    ROUND(SUM(ingresos_millones_usd), 2) AS ingresos_totales,
    ROUND(SUM(ingresos_millones_usd) / SUM(n_juegos), 2) AS ingreso_medio_por_juego
FROM vw_rendimiento_genero_plataforma
GROUP BY genero
HAVING ingreso_medio_por_juego > (
    SELECT SUM(ingresos_millones_usd) / SUM(n_juegos)
    FROM vw_rendimiento_genero_plataforma
)
ORDER BY ingreso_medio_por_juego DESC;

-- CONCLUSION P1:
-- Accion domina el mercado con un 24,5% de los ingresos totales, pero no es el genero
-- mas eficiente por titulo. Plataformas (68,37M por juego) y RPG (67,69M) tienen mejor
-- retorno individual. La recomendacion es invertir en Plataformas en Xbox Series X|S
-- o RPG en Nintendo Switch, que combinan el mayor ingreso medio por titulo
-- con el liderazgo en su plataforma respectiva.


/* 3. P2 — ¿QUE JUEGOS TIENEN DESAJUSTE CRITICA VS MERCADO? */
 
-- 3.1 Clasificacion de juegos segun si crítica y usuarios estan alineados
-- Uso CASE dentro de una subquery para clasificar cada juego, luego GROUP BY sobre esa clasificación
-- Si hay muchos juegos con critica favorable pero usuarios descontentos, hay un problema de expectativas
SELECT
    diagnostico,
    COUNT(*) AS n_juegos
FROM (
    SELECT
        titulo,
        CASE
            WHEN puntuacion_usuarios_media IS NULL
                THEN 'Sin valoracion de usuarios todavia'
            WHEN (nota_critica / 10.0) - puntuacion_usuarios_media >= 1.5
                THEN 'Critica mucho mas favorable que usuarios (riesgo secuela)'
            WHEN puntuacion_usuarios_media - (nota_critica / 10.0) >= 1.5
                THEN 'Usuarios mas favorables que critica (potencial infravalorado)'
            ELSE 'Alineado (critica y usuarios coinciden)'
        END AS diagnostico
    FROM vw_calidad_vs_mercado
) clasificacion
GROUP BY diagnostico
ORDER BY n_juegos DESC;


-- 3.2 Juegos con exito comercial pese a crética baja, y juegos con buena crética pero poco retorno
-- Uso dos tablas temporales: métricas (nota e ingresos por juego) y promedios (medias globales)
-- El CASE cruza cada juego contra esas medias para clasificarlo en uno de los 4 cuadrantes
-- Éxito con crítica baja = franquicia con base de fans; buena crítica y poco retorno = problema de marketing
WITH metricas AS (
    SELECT
        titulo,
        genero,
        ROUND(MAX(nota_critica), 1) AS nota_critica,
        ROUND(SUM(ingresos_millones_usd), 2) AS ingresos_millones_usd
    FROM vw_calidad_vs_mercado
    WHERE ingresos_millones_usd > 0
    GROUP BY titulo, genero
),
promedios AS (
    SELECT
        ROUND(AVG(nota_critica), 1) AS nota_media,
        ROUND(AVG(ingresos_millones_usd), 2) AS ingresos_medios
    FROM metricas
)
SELECT
    m.titulo,
    m.genero,
    m.nota_critica,
    p.nota_media AS nota_media_global,
    m.ingresos_millones_usd,
    p.ingresos_medios AS ingresos_medios_global,
    CASE
        WHEN m.nota_critica < p.nota_media AND m.ingresos_millones_usd > p.ingresos_medios
            THEN 'Exito comercial con critica baja — base de fans fiel'
        WHEN m.nota_critica >= p.nota_media AND m.ingresos_millones_usd <= p.ingresos_medios
            THEN 'Buena critica, retorno bajo — revisar precio o marketing'
        WHEN m.nota_critica >= p.nota_media AND m.ingresos_millones_usd > p.ingresos_medios
            THEN 'Optimo: buena critica y buen retorno'
        ELSE 'Por debajo de la media en ambos ejes'
    END AS diagnostico
FROM metricas m
CROSS JOIN promedios p
ORDER BY m.ingresos_millones_usd DESC
LIMIT 50;


-- 3.3 Juegos sin ninguna reseña de usuarios todavia
-- Uso LEFT JOIN con resenas_usuarios y filtro WHERE IS NULL para detectar los que no tienen ninguna fila
-- Son titulos sobre los que la editora deberia impulsar campañas de feedback antes de aprobar una secuela
SELECT
    j.titulo,
    g.nombre_genero AS genero,
    YEAR(MIN(j.fecha_lanzamiento)) AS anio_lanzamiento,
    ROUND(MAX(j.nota_critica), 1) AS nota_critica,
    SUM(fn_ingresos_estimados(j.juego_id)) AS ingresos_estimados_millones
FROM juegos j
INNER JOIN generos g ON g.genero_id = j.genero_id
LEFT JOIN resenas_usuarios ru ON ru.juego_id = j.juego_id
WHERE ru.resena_id IS NULL
GROUP BY j.titulo, g.nombre_genero
ORDER BY ingresos_estimados_millones DESC
LIMIT 30;

-- CONCLUSION P2:
-- De los 490 juegos del catalogo, 187 tienen critica y usuarios alineados, pero hay 102
-- donde la critica es significativamente mas favorable que los usuarios, un riesgo claro
-- antes de aprobar una secuela. En el desajuste comercial, Grand Theft Auto V lidera con
-- 2.914 millones de ingresos y nota 79.2, por encima de la media global de 64.9.
-- Lo cual cuadra bastante con las expectetivas actuales de GTA VI.


/* 4. P3 — ¿CON QUE EDITORAS PRIORIZAR COLABORACIONES? */
 
-- 4.1 Ranking de editoras por ingresos totales y por calidad de crítica
-- Uso dos RANK() OVER distintos en la misma query para tener dos rankings simultaneos
-- El de ingresos muestra quien genera mas valor económico, el de calidad si ese valor viene de buenos juegos
SELECT
    editora,
    n_juegos,
    nota_critica_media,
    ingresos_totales_millones_usd,
    RANK() OVER (ORDER BY ingresos_totales_millones_usd DESC) AS ranking_ingresos,
    RANK() OVER (ORDER BY nota_critica_media DESC) AS ranking_calidad
FROM vw_rendimiento_editoras
ORDER BY ranking_ingresos;


-- 4.2 Clasificacion de editoras en cuadrantes calidad-rentabilidad
-- Uso dos tablas temporales: metricas_editora (datos de cada editora) y promedios (medias globales)
-- El CASE clasifica cada editora en uno de 4 cuadrantes comparando contra esas medias via CROSS JOIN
-- Los socios prioritarios son los que superan la media en calidad y en rentabilidad a la vez
WITH metricas_editora AS (
    SELECT editora, n_juegos, nota_critica_media, ingresos_totales_millones_usd
    FROM vw_rendimiento_editoras
    WHERE ingresos_totales_millones_usd > 0
),
promedios AS (
    SELECT
        ROUND(AVG(nota_critica_media), 1) AS nota_media,
        ROUND(AVG(ingresos_totales_millones_usd), 2) AS ingresos_medios
    FROM metricas_editora
)
SELECT
    me.editora,
    me.n_juegos,
    me.nota_critica_media,
    me.ingresos_totales_millones_usd,
    p.nota_media AS nota_media_global,
    p.ingresos_medios AS ingresos_medios_global,
    CASE
        WHEN me.nota_critica_media >= p.nota_media AND me.ingresos_totales_millones_usd >= p.ingresos_medios
            THEN 'SOCIO PRIORITARIO: calidad y rentabilidad sobre la media'
        WHEN me.nota_critica_media >= p.nota_media
            THEN 'Buena calidad, rentabilidad baja — potencial con mas inversion'
        WHEN me.ingresos_totales_millones_usd >= p.ingresos_medios
            THEN 'Alto retorno, calidad mejorable — revisar pipeline creativo'
        ELSE 'Por debajo de la media en ambos ejes'
    END AS clasificacion
FROM metricas_editora me
CROSS JOIN promedios p
ORDER BY me.ingresos_totales_millones_usd DESC;


-- 4.3 Evolucion interanual de ingresos del mercado con variacion porcentual
-- Uso una tabla temporal con los ingresos por año y LAG() para acceder al valor del año anterior
-- Contextualiza si el crecimiento de una editora es merito propio o va con la tendencia del mercado
WITH ingresos_anuales AS (
    SELECT
        anio,
        ROUND(SUM(unidades_vendidas * precio_medio), 2) AS ingresos
    FROM ventas
    GROUP BY anio
)
SELECT
    anio,
    ingresos                                                              AS ingresos_millones_usd,
    LAG(ingresos) OVER (ORDER BY anio)                                    AS ingresos_anio_anterior,
    ROUND(
        100.0 * (ingresos - LAG(ingresos) OVER (ORDER BY anio))
        / NULLIF(LAG(ingresos) OVER (ORDER BY anio), 0)
    , 1)                                                                  AS variacion_pct_interanual
FROM ingresos_anuales
ORDER BY anio;

-- CONCLUSION P3:
-- Nintendo lidera en ambos ejes con 32.437M de ingresos y nota media de 66.7,
-- clasificandose como socio prioritario junto a Take-Two Interactive, Activision
-- y Microsoft Game Studios. Sony Computer Entertainment y Electronic Arts generan
-- alto retorno (10.984M y 7.663M respectivamente) pero con calidad mejorable por
-- debajo de la media global de 64.3. En cuanto a los titulos mas rentables,
-- Wii Sports encabeza con 2.152M seguido de Wii Sports Resort (1.543M) y
-- Grand Theft Auto V (1.457M), ambos de Nintendo y Take-Two Interactive,
-- los dos socios prioritarios mas solidos del catalogo.
