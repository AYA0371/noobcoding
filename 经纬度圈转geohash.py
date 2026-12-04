import csv
import geohash
from shapely.geometry import Polygon, box

def parse_jwd(jwd_str):
    points = []
    for part in jwd_str.split(';'):
        if not part.strip():
            continue
        lon_str, lat_str = part.split(',')
        lon = float(lon_str.strip())
        lat = float(lat_str.strip())
        points.append((lon, lat))  # 注意：经度在前，纬度在后
    return points

def get_geohash6_set(polygon, step=0.001):
    minx, miny, maxx, maxy = polygon.bounds
    geohash_set = set()
    lon = minx
    while lon <= maxx:
        lat = miny
        while lat <= maxy:
            # geohash.encode 参数顺序：纬度，经度
            gh = geohash.encode(lat, lon, precision=6)
            geohash_set.add(gh)
            lat += step
        lon += step
    return geohash_set

def geohash_to_box(gh):
    lat_center, lon_center, lat_err, lon_err = geohash.decode_exactly(gh)
    min_lat = lat_center - lat_err
    max_lat = lat_center + lat_err
    min_lon = lon_center - lon_err
    max_lon = lon_center + lon_err
    return box(min_lon, min_lat, max_lon, max_lat)

def main(input_file, output_file):
    with open(input_file, 'r', encoding='utf-8') as f:
        reader = csv.DictReader(f)
        rows = list(reader)

    results = []  # 存储 (type, geohash6)

    for row in rows:
        type_val = row['type']
        jwd_str = row['jwd']
        points = parse_jwd(jwd_str)
        polygon = Polygon(points)

        # 获取所有可能的geohash6
        gh_set = get_geohash6_set(polygon, step=0.001)
        print(f"类型 {type_val} 候选geohash数量: {len(gh_set)}")

        for gh in gh_set:
            gh_box = geohash_to_box(gh)
            if polygon.intersects(gh_box):
                results.append((type_val, gh))

    # 写入输出CSV
    with open(output_file, 'w', newline='', encoding='utf-8') as f:
        writer = csv.writer(f)
        writer.writerow(['type', 'geohash6'])
        writer.writerows(results)

    print(f"处理完成，共输出 {len(results)} 条记录到 {output_file}")

if __name__ == '__main__':
    main('输入文件路径/文件名.csv', '输出文件路径/文件名.csv')
