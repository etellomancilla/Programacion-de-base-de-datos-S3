-- Caso 1
ALTER SESSION SET NLS_DATE_FORMAT = 'DD/MM/YYYY';

-- Variable bind (contiene el año de referencia)
VARIABLE anio_ref NUMBER;
EXEC :anio_ref := EXTRACT(YEAR FROM SYSDATE) - 1;

-- Verificar el valor asignado a la variable BIND
SELECT :anio_ref AS anio_referencia FROM DUAL;

-- Se trunca la tabla PAGO_MOROSO FUERA del bloque anonimo PL/SQL (para no duplicar datos)
TRUNCATE TABLE PAGO_MOROSO;
-- BLOQUE PL/SQL ANONIMO
DECLARE

    CURSOR c_morosos(p_anio_ref NUMBER) IS
        SELECT  p.pac_run,
                p.dv_run                                        AS pac_dv_run,
                p.pnombre || ' ' || p.snombre || ' ' ||
                p.apaterno || ' ' || p.amaterno                 AS pac_nombre,
                a.ate_id,
                pa.fecha_venc_pago,
                pa.fecha_pago,
                TRUNC(pa.fecha_pago - pa.fecha_venc_pago)       AS dias_morosidad,
                e.nombre                                        AS especialidad_nombre,
                a.esp_id,
                p.fecha_nacimiento,
                p.apaterno
        FROM    PAGO_ATENCION pa
                JOIN ATENCION a      ON pa.ate_id = a.ate_id
                JOIN PACIENTE p      ON a.pac_run = p.pac_run
                JOIN ESPECIALIDAD e  ON a.esp_id  = e.esp_id
        WHERE   EXTRACT(YEAR FROM pa.fecha_venc_pago) = p_anio_ref
          AND   pa.fecha_pago > pa.fecha_venc_pago
        ORDER BY pa.fecha_venc_pago ASC, p.apaterno ASC;

    -- Cursor auxiliar que obtiene el catalogo completo de descuentos para pacientes de la tercera edad.
    CURSOR c_descto_3ra_edad IS
        SELECT  anno_ini,
                anno_ter,
                porcentaje_descto
        FROM    PORC_DESCTO_3RA_EDAD
        ORDER BY anno_ini;

    -- VARIABLES LOCALES
    -- Variable para almacenar la multa por dia de atraso segun especialidad
    v_multa_dia         NUMBER(8);
    -- Variable para almacenar la multa total
    v_multa_total       NUMBER(8);
    -- Variable para almacenar la edad del paciente en años
    v_edad_paciente     NUMBER(3);
    -- Variable para almacenar el porcentaje de descuento de tercera edad
    v_porcentaje_desc   NUMBER(4) := 0;
    -- Variable para almacenar la multa final despues de aplicar descuento
    v_multa_final       NUMBER(8);
    -- Variable bandera para indicar si se encontro descuento de tercera edad
    v_encontro_descto   BOOLEAN;
    -- Variable contador de registros procesados
    v_contador          NUMBER := 0;
BEGIN
    
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('PROCESO DE CALCULO DE MOROSIDAD - CLINICA SALUDNOVA');
    DBMS_OUTPUT.PUT_LINE('Anio de referencia: ' || :anio_ref);
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE(' ');

    FOR reg IN c_morosos(:anio_ref) LOOP

 -- CALCULO DE MULTA POR DIA DE ATRASO 
    
        
        v_multa_dia := CASE
            WHEN reg.esp_id IN (100, 300)   THEN 1450   -- Cirugia General y Dermatologia
            WHEN reg.esp_id = 200           THEN 1300   -- Ortopedia y Traumatologia
            WHEN reg.esp_id IN (400, 900)   THEN 1950   -- Inmunologia y Otorrinolaringologia
            WHEN reg.esp_id IN (500, 600)   THEN 2500   -- Fisiatria y Medicina Interna
            WHEN reg.esp_id = 700           THEN 1850   -- Medicina General
            WHEN reg.esp_id = 800           THEN 2500   -- Neurologia
            WHEN reg.esp_id IN (1400, 1800) THEN 2750   -- Cirugia Digestiva y Reumatologia
            ELSE 2900                                    -- Valor por defecto para el resto
        END;
 -- CALCULO DE MULTA TOTAL
        
        v_multa_total := reg.dias_morosidad * v_multa_dia;

-- CALCULO DE EDAD DEL PACIENTE Y BENEFICIO TERCERA EDAD
        
        v_edad_paciente := TRUNC(MONTHS_BETWEEN(SYSDATE, reg.fecha_nacimiento) / 12);
        
        -- Inicializar variables de descuento
        v_porcentaje_desc := 0;
        v_encontro_descto := FALSE;
        
        FOR desc_reg IN c_descto_3ra_edad LOOP
            IF v_edad_paciente >= desc_reg.anno_ini AND 
               v_edad_paciente <= desc_reg.anno_ter THEN
                v_porcentaje_desc := desc_reg.porcentaje_descto;
                v_encontro_descto := TRUE;
                EXIT;  
            END IF;
        END LOOP;

-- CALCULO DE MULTA FINAL CON DESCUENTO
        
        IF v_encontro_descto THEN
            v_multa_final := v_multa_total - TRUNC(v_multa_total * v_porcentaje_desc / 100);
        ELSE
            v_multa_final := v_multa_total;
        END IF;

-- INSERCION EN TABLA PAGO_MOROSO
        
        INSERT INTO PAGO_MOROSO (
            pac_run,
            pac_dv_run,
            pac_nombre,
            ate_id,
            fecha_venc_pago,
            fecha_pago,
            dias_morosidad,
            especialidad_atencion,
            monto_multa
        ) VALUES (
            reg.pac_run,
            reg.pac_dv_run,
            reg.pac_nombre,
            reg.ate_id,
            reg.fecha_venc_pago,
            reg.fecha_pago,
            reg.dias_morosidad,
            reg.especialidad_nombre,
            v_multa_final
        );

        -- Incrementar contador de registros procesados
        v_contador := v_contador + 1;

        DBMS_OUTPUT.PUT_LINE(
            'Paciente: ' || reg.pac_nombre ||
            ' | Atencion: ' || reg.ate_id ||
            ' | Dias mora: ' || reg.dias_morosidad ||
            ' | Especialidad: ' || reg.especialidad_nombre ||
            ' | Multa dia: $' || TO_CHAR(v_multa_dia, 'FM999G999', 'NLS_NUMERIC_CHARACTERS=,.') ||
            ' | Multa total: $' || TO_CHAR(v_multa_total, 'FM999G999G999', 'NLS_NUMERIC_CHARACTERS=,.') ||
            CASE 
                WHEN v_encontro_descto THEN 
                    ' | Desc. 3ra edad: ' || v_porcentaje_desc || '% -> Multa final: $' || 
                    TO_CHAR(v_multa_final, 'FM999G999G999', 'NLS_NUMERIC_CHARACTERS=,.')
                ELSE ''
            END
        );

    END LOOP;
-- CONFIRMAR TRANSACCION Y MOSTRAR RESUMEN
    COMMIT;

    DBMS_OUTPUT.PUT_LINE(' ');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('PROCESO FINALIZADO EXITOSAMENTE');
    DBMS_OUTPUT.PUT_LINE('Total de registros morosos procesados: ' || v_contador);
    DBMS_OUTPUT.PUT_LINE('Anio de referencia procesado: ' || :anio_ref);
    DBMS_OUTPUT.PUT_LINE('============================================================');

EXCEPTION
-- MANEJO DE EXCEPCIONES
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLCODE || ' - ' || SQLERRM);
        RAISE;
END;
/


-- SECCION 4: CONSULTA DE VERIFICACION

SELECT  pac_run || '-' || pac_dv_run AS "RUN_PACIENTE",
        pac_nombre                   AS "PAC_NOMBRE",
        ate_id                       AS "ATE_ID",
        TO_CHAR(fecha_venc_pago, 'DD/MM/YYYY') AS "FECHA_VENC_PAGO",
        TO_CHAR(fecha_pago, 'DD/MM/YYYY')      AS "FECHA_PAGO",
        dias_morosidad               AS "DIAS_MOROSIDAD",
        especialidad_atencion        AS "ESPECIALIDAD_ATENCION",
        monto_multa                  AS "MONTO_MULTA"
FROM    PAGO_MOROSO
ORDER BY fecha_venc_pago ASC, pac_nombre ASC;





-- Caso 2

VARIABLE anio_proceso NUMBER;
EXEC :anio_proceso := EXTRACT(YEAR FROM SYSDATE) - 1;

-- Verificar el valor asignado a la variable BIND
SELECT :anio_proceso AS anio_proceso FROM DUAL;

TRUNCATE TABLE MEDICO_SERVICIO_COMUNIDAD;

-- SECCION 3: BLOQUE PL/SQL ANONIMO

SET SERVEROUTPUT ON;

DECLARE

    CURSOR c_unidades IS
        SELECT  uni_id,
                nombre
        FROM    UNIDAD
        ORDER BY nombre;

    CURSOR c_medicos(p_uni_id NUMBER, p_anio NUMBER) IS
        SELECT  m.med_run,
                m.dv_run,
                m.pnombre || ' ' || m.snombre || ' ' ||
                m.apaterno || ' ' || m.amaterno             AS nombre_medico,
                m.apaterno,
                NVL(
                    (SELECT COUNT(*)
                     FROM   ATENCION a
                     WHERE  a.med_run = m.med_run
                       AND  EXTRACT(YEAR FROM a.fecha_atencion) = p_anio
                    ), 0
                )                                            AS total_atenciones
        FROM    MEDICO m
        WHERE   m.uni_id = p_uni_id
        ORDER BY m.apaterno;

    -- VARIABLES LOCALES

    -- Variable para almacenar el destino/servicio asignado al medico
    v_destinacion       VARCHAR2(50);
    -- Variable contador de registros procesados
    v_contador          NUMBER := 0;
    -- Variable para almacenar el nombre de la unidad actual
    v_nombre_unidad     VARCHAR2(40);

BEGIN

    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('PROCESO MEDICOS AL SERVICIO DE LA COMUNIDAD');
    DBMS_OUTPUT.PUT_LINE('Anio de referencia (atenciones): ' || :anio_proceso);
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE(' ');

-- Recorrer todas las unidades de la clinica
    FOR reg_uni IN c_unidades LOOP

        v_nombre_unidad := reg_uni.nombre;

        DBMS_OUTPUT.PUT_LINE('--- Procesando Unidad: ' || v_nombre_unidad || ' ---');

-- Recorrer todos los medicos de la unidad actual
        FOR reg_med IN c_medicos(reg_uni.uni_id, :anio_proceso) LOOP


-- Atencion Adulto y Atencion Ambulatoria -> SAPU
            IF reg_uni.uni_id IN (400, 100) THEN
                v_destinacion := 'Servicio de Atencion Primaria de Urgencia (SAPU)';

-- Atencion Urgencia con 0 a 3 atenciones -> SAPU
            ELSIF reg_uni.uni_id = 200 AND reg_med.total_atenciones <= 3 THEN
                v_destinacion := 'Servicio de Atencion Primaria de Urgencia (SAPU)';
-- Atencion Urgencia con mas de 3 atenciones -> Hospitales
            ELSIF reg_uni.uni_id = 200 AND reg_med.total_atenciones > 3 THEN
                v_destinacion := 'Hospitales del area de la Salud Publica';

-- Cirugia y Cirugia Plastica con mas de 3 -> Hospitales
            ELSIF reg_uni.uni_id IN (700, 800) AND reg_med.total_atenciones > 3 THEN
                v_destinacion := 'Hospitales del area de la Salud Publica';

-- Psiquiatria y Salud Mental -> CESFAM
            ELSIF reg_uni.uni_id = 600 THEN
                v_destinacion := 'Centros de Salud Familiar (CESFAM)';

-- Resto de unidades
            ELSE
                v_destinacion := 'Consultorios Generales';

            END IF;


            INSERT INTO MEDICO_SERVICIO_COMUNIDAD (
                unidad,
                run_medico,
                nombre_medico,
                total_aten_medicas,
                destinacion
            ) VALUES (
                reg_uni.nombre,
                TO_CHAR(reg_med.med_run),
                reg_med.nombre_medico,
                reg_med.total_atenciones,
                v_destinacion
            );

            -- Incrementar contador
            v_contador := v_contador + 1;

            DBMS_OUTPUT.PUT_LINE(
                '  Medico: ' || reg_med.nombre_medico ||
                ' | RUN: ' || reg_med.med_run ||
                ' | Atenciones: ' || reg_med.total_atenciones ||
                ' | Destino: ' || v_destinacion
            );

        END LOOP;

    END LOOP;

    COMMIT;

    DBMS_OUTPUT.PUT_LINE(' ');
    DBMS_OUTPUT.PUT_LINE('============================================================');
    DBMS_OUTPUT.PUT_LINE('PROCESO FINALIZADO EXITOSAMENTE');
    DBMS_OUTPUT.PUT_LINE('Total de medicos asignados a servicios: ' || v_contador);
    DBMS_OUTPUT.PUT_LINE('Anio de referencia procesado: ' || :anio_proceso);
    DBMS_OUTPUT.PUT_LINE('============================================================');

EXCEPTION

    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLCODE || ' - ' || SQLERRM);
        RAISE;
END;
/



SELECT  id_med_scomun   AS "ID",
        unidad          AS "UNIDAD",
        run_medico      AS "RUN_MEDICO",
        nombre_medico   AS "NOMBRE_MEDICO",
        total_aten_medicas AS "TOTAL_ATEN_MEDICAS",
        destinacion     AS "DESTINACION"
FROM    MEDICO_SERVICIO_COMUNIDAD
ORDER BY unidad ASC, nombre_medico ASC;
