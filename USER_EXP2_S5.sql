--=============================================

--Habilitamos salida por consola
SET SERVEROUTPUT ON

--Variable bind para definir el año de ejecución
VARIABLE v_periodo NUMBER
EXEC :v_periodo := 2026;

DECLARE
    
    --Variables de control del proceso       
    v_total_registros      NUMBER := 0;
    v_registros_procesados NUMBER := 0;
    
    --Variables de cálculo
    v_aporte_sbif          NUMBER;
    v_porcentaje_sbif      NUMBER;
    v_mes_anno             VARCHAR2(6);
    v_periodo              NUMBER;
    
    --Variables para el resumen
    v_monto_total_resumen  NUMBER;
    v_aporte_total_resumen NUMBER;

    
    --VARRAY: tipos de transacción válidos
    TYPE t_varray_tptran IS VARRAY(2) OF NUMBER;
    v_tipos_transaccion t_varray_tptran := t_varray_tptran(102, 103);


    --Registro pl-sql para manejar una transacción completa
    TYPE r_transaccion IS RECORD (
        numrun                  CLIENTE.numrun%TYPE,
        dvrun                   CLIENTE.dvrun%TYPE,
        nro_tarjeta             TARJETA_CLIENTE.nro_tarjeta%TYPE,
        nro_transaccion         TRANSACCION_TARJETA_CLIENTE.nro_transaccion%TYPE,
        fecha_transaccion       TRANSACCION_TARJETA_CLIENTE.fecha_transaccion%TYPE,
        cod_tptran_tarjeta      TIPO_TRANSACCION_TARJETA.cod_tptran_tarjeta%TYPE,
        nombre_tptran_tarjeta   TIPO_TRANSACCION_TARJETA.nombre_tptran_tarjeta%TYPE,
        monto_total_transaccion TRANSACCION_TARJETA_CLIENTE.monto_total_transaccion%TYPE
    );
    v_transaccion r_transaccion;

    --Cursor explícito principal - obtiene todas las transacciones del año que se indica
    CURSOR c_transacciones IS
        SELECT
            c.numrun,
            c.dvrun,
            tc.nro_tarjeta,
            ttc.nro_transaccion,
            ttc.fecha_transaccion,
            ttt.cod_tptran_tarjeta,
            ttt.nombre_tptran_tarjeta,
            ttc.monto_total_transaccion
        FROM TRANSACCION_TARJETA_CLIENTE ttc
        JOIN TARJETA_CLIENTE tc
            ON ttc.nro_tarjeta = tc.nro_tarjeta
        JOIN CLIENTE c
            ON tc.numrun = c.numrun
        JOIN TIPO_TRANSACCION_TARJETA ttt
            ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_periodo
          AND ttt.cod_tptran_tarjeta IN (102, 103)
        ORDER BY
            ttc.fecha_transaccion,
            c.numrun;

    
    --Cursor explícito con parámetro - resumen mensual
    CURSOR c_resumen (p_mes_anno VARCHAR2, p_tipo_transaccion VARCHAR2) IS
    SELECT
        SUM(monto_transaccion) AS total_monto,
        SUM(aporte_sbif)       AS total_aporte
    FROM DETALLE_APORTE_SBIF
    WHERE TO_CHAR(fecha_transaccion, 'MMYYYY') = p_mes_anno
      AND tipo_transaccion = p_tipo_transaccion;


    
    --Excepción definida por el usuario   
    e_tramo_sbif_no_encontrado EXCEPTION;

BEGIN
    --Asignamos la variable bing
    v_periodo := :v_periodo;

    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

    v_registros_procesados := 0;

    
    --Procesamiento del DETALLE
    OPEN c_transacciones;

    LOOP
        FETCH c_transacciones INTO v_transaccion;
        EXIT WHEN c_transacciones%NOTFOUND;

        --Buscar porcentaje SBIF según tramo
        BEGIN
            SELECT porc_aporte_sbif
            INTO v_porcentaje_sbif
            FROM TRAMO_APORTE_SBIF
            WHERE v_transaccion.monto_total_transaccion
                  BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE e_tramo_sbif_no_encontrado;
        END;

        --Cálculo del aporte (redondeado)
        v_aporte_sbif :=
            ROUND(v_transaccion.monto_total_transaccion *
                  (v_porcentaje_sbif / 100));

        --Construcción del período (mmyyyy)
        v_mes_anno := TO_CHAR(v_transaccion.fecha_transaccion, 'MMYYYY');

        --Inserción en DETALLE_APORTE_SBIF
        INSERT INTO DETALLE_APORTE_SBIF (
            numrun,
            dvrun,
            nro_tarjeta,
            nro_transaccion,
            fecha_transaccion,
            tipo_transaccion,
            monto_transaccion,
            aporte_sbif
        ) VALUES (
            v_transaccion.numrun,
            v_transaccion.dvrun,
            v_transaccion.nro_tarjeta,
            v_transaccion.nro_transaccion,
            v_transaccion.fecha_transaccion,
            v_transaccion.nombre_tptran_tarjeta,
            v_transaccion.monto_total_transaccion,
            v_aporte_sbif
        );

        v_registros_procesados := v_registros_procesados + 1;
    END LOOP;

    CLOSE c_transacciones;

    
       --Total esperado de registros
       
    SELECT COUNT(*)
        INTO v_total_registros
        FROM TRANSACCION_TARJETA_CLIENTE ttc
        JOIN TARJETA_CLIENTE tc
            ON ttc.nro_tarjeta = tc.nro_tarjeta
        JOIN CLIENTE c
            ON tc.numrun = c.numrun
        JOIN TIPO_TRANSACCION_TARJETA ttt
            ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_periodo
            AND ttt.cod_tptran_tarjeta IN (102, 103);


    --Generación del resumen mensual
    FOR r_resumen_base IN (
        SELECT DISTINCT
            TO_CHAR(fecha_transaccion, 'MMYYYY') AS mes_anno,
            tipo_transaccion
        FROM DETALLE_APORTE_SBIF
     ) LOOP
        OPEN c_resumen(
            r_resumen_base.mes_anno,
            r_resumen_base.tipo_transaccion
        );

        FETCH c_resumen INTO
            v_monto_total_resumen,
            v_aporte_total_resumen;

        CLOSE c_resumen;

        INSERT INTO RESUMEN_APORTE_SBIF (
            mes_anno,
            tipo_transaccion,
            monto_total_transacciones,
            aporte_total_abif
        ) VALUES (
            r_resumen_base.mes_anno,
            r_resumen_base.tipo_transaccion,
            v_monto_total_resumen,
            v_aporte_total_resumen
        );
    END LOOP;

    --Control de commit
    IF v_registros_procesados = v_total_registros THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('Proceso finalizado correctamente.');
    ELSE
        RAISE_APPLICATION_ERROR(
            -20001,
            'Error: no se procesaron todas las transacciones esperadas.'
        );
    END IF;

EXCEPTION
    --Excepción predefinida
    WHEN NO_DATA_FOUND THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE(
            'Error: no se encontraron datos durante el proceso.'
        );

    --Excepción definida por el usuario
    WHEN e_tramo_sbif_no_encontrado THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE(
            'Error de negocio: no existe tramo SBIF para el monto procesado.'
        );

    --Excepción no predefinida
    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE(
            'Error inesperado: ' || SQLERRM
        );
END;
/

--CONSULTAS SELECT

-- TABLA DETALLE_APORTE_SBIF 
SELECT *
FROM detalle_aporte_sbif
ORDER BY nro_transaccion ASC;

-- TABLA RESUMEN_APORTE_SBIF
SELECT *
FROM resumen_aporte_sbif
ORDER BY mes_anno, tipo_transaccion;






