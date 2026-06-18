# Proyecto SQL — Industria del Videojuego

**Módulo:** SQL — Master en Data Science & Ai de Evolve
**Motor:** MySQL 8+  
**IDE:** DBeaver  
**Dataset base:** [VGChartz Sales Data](https://www.kaggle.com/datasets/gregorut/videogamesales) (scrape público, ~16.000 juegos)

> ⚠️ **Nota sobre los datos:** aunque el dataset de origen es real, este proyecto trabaja únicamente con **500 títulos** extraídos del mismo. Varios campos que no estaban disponibles en el CSV original (nota de crítica, precio de lanzamiento, valoraciones de usuarios, fechas exactas de lanzamiento) han sido **generados o estimados con IA** a partir de los datos de ventas reales. Por tanto, aunque los títulos y las cifras de ventas por región son reales, otros campos pueden no coincidir con los valores reales de cada juego. El objetivo del proyecto es demostrar el diseño de un modelo relacional y el dominio de SQL, no construir una fuente de verdad sobre la industria del videojuego.

---

## Descripción del proyecto

Base de datos relacional sobre la industria del videojuego que permite responder tres preguntas de negocio reales:

- ¿En qué combinación **género + plataforma** debería invertir una editora su próximo lanzamiento?
- ¿Qué juegos presentan un **desajuste entre crítica y mercado** que supone un riesgo antes de aprobar una secuela?
- ¿Con qué **editoras** conviene priorizar acuerdos o exclusivas según su ratio calidad-rentabilidad?

---

## Estructura de archivos

| Archivo | Descripción |
|---|---|
| `01_schema.sql` | DDL: creación de base de datos, tablas, índices, función y trigger |
| `02_data.sql` | DML: carga de datos reales (VGChartz) con ~100 errores intencionados |
| `03_cleaning.sql` | Calidad de datos: detección, corrección y carga de la tabla de hechos |
| `04_eda.sql` | Vistas de negocio, EDA y consultas analíticas documentadas |

---

## Modelo de datos

### Tabla de hechos

| Tabla | Granularidad |
|---|---|
| `ventas` | 1 fila = unidades vendidas de 1 juego, en 1 plataforma, 1 región, durante 1 año |

### Tablas de dimensiones

| Tabla | Descripción |
|---|---|
| `juegos` | Catálogo de 490 títulos reales (top ventas VGChartz) |
| `generos` | 9 géneros: Acción, Aventura, RPG, Deportes, Estrategia, Shooter, Plataformas, Simulación, Carreras |
| `desarrolladoras` | 21 estudios (11 reales + 10 ficticios para volumen) |
| `editoras` | 20 publishers (10 reales: Nintendo, EA, Sony, Activision, Ubisoft, Microsoft, Take-Two, THQ, Capcom, Konami + 10 ficticios) |
| `plataformas` | 6 plataformas: PS5, Xbox Series X\|S, Nintendo Switch, PC, PS4, Xbox One |
| `regiones` | 4 regiones: Norteamérica, Europa, Japón, Resto del Mundo |

### Tablas auxiliares

| Tabla | Descripción |
|---|---|
| `resenas_usuarios` | Valoración media de usuarios por juego x plataforma (escala 0-10) |
| `auditoria_precios` | Log automático de cambios de precio (via trigger `trg_juegos_au_precio`) |
| `stg_ventas_raw` | Staging de ventas en bruto (todo VARCHAR), usada como paso intermedio de ingesta |

### Diagrama ER

> Exportable desde DBeaver: clic derecho sobre `videojuegos_db` → **ER Diagram**

Relaciones principales:
- `ventas` → `juegos`, `plataformas`, `regiones` (3 FK)
- `juegos` → `generos`, `desarrolladoras`, `editoras` (3 FK)
- `resenas_usuarios` → `juegos`, `plataformas` (2 FK + UNIQUE juego x plataforma)

---

## Flujo de ejecución

Ejecutar los scripts **en orden** desde DBeaver (seleccionar todo con `Ctrl+A` y ejecutar con `Alt+X`):

```
01_schema.sql  →  02_data.sql  →  03_cleaning.sql  →  04_eda.sql
```

Cada script puede relanzarse desde cero:
- `01_schema.sql` hace `DROP DATABASE IF EXISTS` al inicio — borra y recrea todo.
- `02_data.sql` hace `TRUNCATE` / `DROP TABLE IF EXISTS` de todas las tablas al inicio.

---

## Decisiones de diseño destacadas

### Sobre la fiabilidad de los datos

Los **títulos y las ventas por región** (Norteamérica, Europa, Japón, Resto del Mundo) provienen directamente del dataset de VGChartz y son datos reales. Los siguientes campos han sido **estimados o generados con IA**:

- `nota_critica` — estimada a partir de las ventas globales con ruido aleatorio, no extraída de Metacritic.
- `precio_lanzamiento` — valor representativo del periodo, no el precio histórico exacto.
- `puntuacion_usuarios` — generada sintéticamente con correlación aproximada a la nota de crítica.
- `fecha_lanzamiento` — el año es real, pero el día y mes exactos son aleatorios.
- `desarrolladora_id` — asignada de forma semi-aleatoria entre el catálogo de estudios.

Cualquier conclusión de negocio debe interpretarse como un ejercicio académico, no como un análisis real de la industria.

---

### ¿Por qué `precio_lanzamiento` y `nota_critica` son nullable en `juegos`?

Los datos llegan "sucios" desde `02_data.sql` (~20% de registros con errores intencionados). Si se pusieran los `CHECK` constraints desde el principio, el INSERT fallaría. Los constraints se añaden en `03_cleaning.sql` después de limpiar los datos, simulando el flujo real de un pipeline ETL.

### ¿Por qué existe `stg_ventas_raw`?

Simula cómo llegan los datos de un sistema externo (CSV, ERP): todo en `VARCHAR`, sin validaciones. `03_cleaning.sql` normaliza plataformas y regiones (sinónimos, mayúsculas), parsea fechas en 3 formatos distintos con `STR_TO_DATE` + `CASE` + `REGEXP`, castea tipos numéricos y descarta filas inválidas. Solo lo que pasa la limpieza entra en `ventas`.

### ¿Por qué dos índices?

- `idx_juegos_fecha_lanzamiento`: las consultas filtran y agrupan frecuentemente por año de lanzamiento.
- `idx_ventas_juego_anio` (compuesto): la función `fn_ingresos_estimados` hace un `SUM` sobre `ventas` filtrando por `juego_id`, y muchas consultas también filtran por `anio`. El índice compuesto cubre ambos patrones de acceso en una sola estructura.

---

## Calidad de datos (`03_cleaning.sql`)

| Tipo de error | Cantidad aprox. | Corrección aplicada |
|---|---|---|
| `nota_critica` NULL | 25 registros | Imputación con media del género |
| `nota_critica` fuera de rango (<0 o >100) | 20 registros | Convertir a NULL → imputar con media |
| `precio_lanzamiento` NULL | 25 registros | Precio más frecuente del mismo género |
| `precio_lanzamiento` negativo | 20 registros | `ABS()` del valor |
| Títulos duplicados | 10 registros | `ROW_NUMBER() OVER (PARTITION BY)` + `DELETE` |
| `puntuacion_usuarios` > 10 | ~15 registros | Dividir entre 10 (error de escala) |
| `num_resenas` NULL | ~17 registros | Sustituir por 0 |
| Fechas en formato no-ISO | ~99 filas staging | `STR_TO_DATE` con 3 formatos via `CASE` + `REGEXP` |
| Unidades inválidas (`N/A`, negativas) | ~99 filas staging | Descartadas del INSERT en `ventas` |

---

## Técnicas SQL utilizadas

| Técnica | Dónde |
|---|---|
| `INSERT` / `UPDATE` / `DELETE` | `02_data.sql`, `03_cleaning.sql` |
| `CAST` | `03_cleaning.sql` — conversión de staging |
| Funciones de fecha (`STR_TO_DATE`, `YEAR`) | `03_cleaning.sql`, `04_eda.sql` |
| `SUM` / `COUNT` / `AVG` | Todos los archivos |
| Subqueries | `03_cleaning.sql` (DELETE), `04_eda.sql` (HAVING, FROM, SELECT) |
| `INNER JOIN` / `LEFT JOIN` | Vistas y consultas de `04_eda.sql` |
| `CASE` | `03_cleaning.sql` (parseo fechas), `04_eda.sql` (4 bloques) |
| Subconsultas temporales encadenadas (`WITH`) | `04_eda.sql` — consultas 2.2, 3.2, 4.2, 4.3, 5.2 |
| Funciones ventana (`OVER`, `PARTITION BY`) | `ROW_NUMBER` en `03_cleaning.sql`; `RANK`, `LAG`, `SUM OVER` en `04_eda.sql` |
| Transacciones (`START TRANSACTION` / `COMMIT` / `ROLLBACK`) | `03_cleaning.sql` — 3 transacciones + demo de ROLLBACK |
| Índices con justificación | `01_schema.sql` |
| `VIEW` | `04_eda.sql` — 3 vistas de negocio |
| `FUNCTION` | `01_schema.sql` — `fn_ingresos_estimados` |
| Trigger (bonus) | `01_schema.sql` — `trg_juegos_au_precio` |

---

## Insights de negocio obtenidos

**P1 — ¿Dónde invertir?**  
Acción domina el mercado con un 24,5% de los ingresos totales, pero no es el género más eficiente por título. Plataformas (68,37M por juego) y RPG (67,69M) tienen mejor retorno individual. La recomendación es invertir en Plataformas en Xbox Series X|S o RPG en Nintendo Switch, que combinan el mayor ingreso medio por título con el liderazgo en su plataforma respectiva.

**P2 — ¿Qué juegos son un riesgo?**  
De los 490 juegos del catálogo, 102 tienen la crítica significativamente más favorable que los usuarios, un riesgo claro antes de aprobar una secuela. Además, 112 juegos no tienen ninguna valoración de usuarios, encabezados por Wii Sports Resort (1.543M) y Wii Play (895M) — títulos con alto retorno pero sin feedback que respalde una decisión de inversión futura.

**P3 — ¿Con qué editoras colaborar?**  
Nintendo lidera en ambos ejes con 32.437M de ingresos y nota media de 66,7, clasificándose como socio prioritario junto a Take-Two Interactive, Activision y Microsoft Game Studios. Sony y EA generan alto retorno pero con calidad mejorable. Ubisoft y varios publishers medianos tienen buena calidad pero rentabilidad por debajo de la media, con potencial si se aumenta la inversión en marketing.
