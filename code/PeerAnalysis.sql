SELECT 
  msisdn_driver,
  msisdn_psg,
  time_span AS duration_time,
  avg_speed AS move_speed,
  total_distance AS move_distance,
  time_start,
  time_end,
  lon_start AS longitude_start,
  lat_start AS latitude_start,
  lon_end AS longitude_end,
  lat_end AS latitude_end,
  '' AS pass_detail   -- 如需详细轨迹点，需额外聚合（见注释）
FROM (
  -- 有效窗口层：添加行号（后续可用于去重）
  SELECT 
    *,
    ROW_NUMBER() OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_start, time_end) AS seq
  FROM (
    -- 窗口指标层：计算平均速度、连续占比
    SELECT 
      msisdn_driver,
      msisdn_psg,
      time_start,
      lon_start,
      lat_start,
      time_end,
      lon_end,
      lat_end,
      i,
      j,
      point_count,
      time_span,
      total_distance,
      (total_distance / (time_span * 5 * 60)) * 3.6 AS avg_speed,
      point_count / time_span AS continuous_ratio
    FROM (
      -- 窗口聚合层：枚举所有可能的连续窗口 (i 到 j)
      SELECT 
        a.msisdn_driver,
        a.msisdn_psg,
        a.time_splice AS time_start,
        a.longitude_driver AS lon_start,
        a.latitude_driver AS lat_start,
        b.time_splice AS time_end,
        b.longitude_driver AS lon_end,
        b.latitude_driver AS lat_end,
        a.rn AS i,
        b.rn AS j,
        (b.rn - a.rn + 1) AS point_count,
        (b.time_splice - a.time_splice + 1) AS time_span,
        SUM(c.segment_dist) AS total_distance
        -- 如需生成 pass_detail，可在此处聚合点字符串：
        -- , WM_CONCAT(CONCAT(d.time_splice, '|', d.longitude_driver, '|', d.latitude_driver), ';') AS pass_detail
      FROM (
        -- 有序点集 a（起点）
        SELECT 
          msisdn_driver,
          msisdn_psg,
          time_splice,
          longitude_driver,
          latitude_driver,
          ROW_NUMBER() OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS rn,
          LEAD(time_splice) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_time,
          LEAD(longitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lon,
          LEAD(latitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lat
        FROM trajectory
      ) a
      JOIN (
        -- 有序点集 b（终点）
        SELECT 
          msisdn_driver,
          msisdn_psg,
          time_splice,
          longitude_driver,
          latitude_driver,
          ROW_NUMBER() OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS rn,
          LEAD(time_splice) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_time,
          LEAD(longitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lon,
          LEAD(latitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lat
        FROM trajectory
      ) b
        ON a.msisdn_driver = b.msisdn_driver 
       AND a.msisdn_psg = b.msisdn_psg 
       AND a.rn < b.rn
      JOIN (
        -- 相邻点距离表 c（用于计算窗口总距离）
        SELECT 
          msisdn_driver,
          msisdn_psg,
          time_splice,
          longitude_driver,
          latitude_driver,
          rn,
          next_time - time_splice AS time_diff,
          -- 假设存在 haversine 函数计算球面距离（米）
          haversine(longitude_driver, latitude_driver, next_lon, next_lat) AS segment_dist
        FROM (
          -- 有序点集（与 a、b 相同的源，用于提取相邻段）
          SELECT 
            msisdn_driver,
            msisdn_psg,
            time_splice,
            longitude_driver,
            latitude_driver,
            ROW_NUMBER() OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS rn,
            LEAD(time_splice) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_time,
            LEAD(longitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lon,
            LEAD(latitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_lat
          FROM trajectory
        ) d
        WHERE next_time IS NOT NULL   -- 最后一条记录无后续点，无法计算段距离
      ) c
        ON a.msisdn_driver = c.msisdn_driver 
       AND a.msisdn_psg = c.msisdn_psg 
       AND c.rn >= a.rn 
       AND c.rn <= b.rn - 1   -- 只取窗口内的相邻段
      GROUP BY 
        a.msisdn_driver, 
        a.msisdn_psg, 
        a.time_splice, 
        a.longitude_driver, 
        a.latitude_driver,
        b.time_splice, 
        b.longitude_driver, 
        b.latitude_driver, 
        a.rn, 
        b.rn
    ) windows
  ) window_metrics
  WHERE 
    time_span >= FLOOR(6 * 0.85)   -- 最小时间跨度阈值 = floor(6*0.85) = 5
    AND continuous_ratio >= 0.85
    AND avg_speed >= 30.0
) valid_windows
ORDER BY msisdn_driver, msisdn_psg, time_start;



-- 参数区（可根据需要替换为实际值）
WITH 
-- 1. 有序点集：为每个司机-乘客对按时间排序，生成行号，并获取下一个点的信息
ordered_points AS (
  SELECT 
    msisdn_driver,
    msisdn_psg,
    time_splice,
    longitude_driver,
    latitude_driver,
    ROW_NUMBER() OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS rn,
    LEAD(time_splice) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_time_splice,
    LEAD(longitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_longitude_driver,
    LEAD(latitude_driver) OVER (PARTITION BY msisdn_driver, msisdn_psg ORDER BY time_splice) AS next_latitude_driver
  FROM trajectory
),

-- 2. 相邻段距离：计算相邻点之间的时间差和球面距离（需替换 haversine 为实际函数）
segments AS (
  SELECT 
    msisdn_driver,
    msisdn_psg,
    time_splice,
    longitude_driver,
    latitude_driver,
    rn,
    next_time_splice - time_splice AS time_diff,
    -- 假设有一个 haversine 函数计算两点间球面距离（单位：米）
    haversine(longitude_driver, latitude_driver, next_longitude_driver, next_latitude_driver) AS segment_dist
  FROM ordered_points
  WHERE next_time_splice IS NOT NULL   -- 排除最后一条无后续点的记录
),

-- 3. 枚举所有可能的连续窗口 (i, j)，i 为起点行号，j 为终点行号
windows AS (
  SELECT 
    a.msisdn_driver,
    a.msisdn_psg,
    a.time_splice AS time_start,
    a.longitude_driver AS longitude_start,
    a.latitude_driver AS latitude_start,
    b.time_splice AS time_end,
    b.longitude_driver AS longitude_end,
    b.latitude_driver AS latitude_end,
    a.rn AS i,
    b.rn AS j,
    (b.rn - a.rn + 1) AS point_count,
    (b.time_splice - a.time_splice + 1) AS time_span,
    SUM(c.segment_dist) AS total_distance
    -- 如需生成轨迹详情，可在此添加聚合字符串的字段，例如：
    -- , WM_CONCAT(CONCAT(d.time_splice, '|', d.longitude_driver, '|', d.latitude_driver), ';') AS pass_detail
  FROM ordered_points a
  JOIN ordered_points b
    ON a.msisdn_driver = b.msisdn_driver
   AND a.msisdn_psg = b.msisdn_psg
   AND a.rn < b.rn
  JOIN segments c
    ON a.msisdn_driver = c.msisdn_driver
   AND a.msisdn_psg = c.msisdn_psg
   AND c.rn >= a.rn
   AND c.rn <= b.rn - 1   -- 只包含窗口内相邻段
  GROUP BY 
    a.msisdn_driver,
    a.msisdn_psg,
    a.time_splice,
    a.longitude_driver,
    a.latitude_driver,
    b.time_splice,
    b.longitude_driver,
    b.latitude_driver,
    a.rn,
    b.rn
),

-- 4. 计算窗口指标：平均速度 (km/h) 和连续占比
window_metrics AS (
  SELECT 
    msisdn_driver,
    msisdn_psg,
    time_start,
    longitude_start,
    latitude_start,
    time_end,
    longitude_end,
    latitude_end,
    i,
    j,
    point_count,
    time_span,
    total_distance,
    (total_distance / (time_span * 5 * 60)) * 3.6 AS avg_speed,
    point_count / time_span AS continuous_ratio
  FROM windows
),

-- 5. 筛选满足阈值的有效窗口
valid_windows AS (
  SELECT 
    msisdn_driver,
    msisdn_psg,
    time_span AS duration_time,
    avg_speed AS move_speed,
    total_distance AS move_distance,
    time_start,
    time_end,
    longitude_start,
    latitude_start,
    longitude_end,
    latitude_end
    -- 如需轨迹详情，可在此添加 pass_detail 字段
  FROM window_metrics
  WHERE 
    time_span >= FLOOR(6 * 0.85)       -- 最小时间跨度阈值 = floor(6*0.85) = 5
    AND continuous_ratio >= 0.85
    AND avg_speed >= 30.0
)

-- 最终输出（若需按时间排序可加 ORDER BY）
SELECT 
  msisdn_driver,
  msisdn_psg,
  duration_time,
  move_speed,
  move_distance,
  time_start,
  time_end,
  longitude_start,
  latitude_start,
  longitude_end,
  latitude_end
FROM valid_windows
ORDER BY msisdn_driver, msisdn_psg, time_start;
