<?php
header('Content-Type: application/xml; charset=UTF-8');
header('Cache-Control: public, max-age=3600');

$baseUrl = 'https://tenkasidreams.com';
$today = gmdate('Y-m-d');

echo '<?xml version="1.0" encoding="UTF-8"?>' . "\n";
?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc><?= htmlspecialchars($baseUrl . '/', ENT_XML1) ?></loc>
    <lastmod><?= $today ?></lastmod>
    <changefreq>daily</changefreq>
    <priority>1.0</priority>
  </url>
  <url>
    <loc><?= htmlspecialchars($baseUrl . '/privacy.html', ENT_XML1) ?></loc>
    <lastmod><?= $today ?></lastmod>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  <url>
    <loc><?= htmlspecialchars($baseUrl . '/terms.html', ENT_XML1) ?></loc>
    <lastmod><?= $today ?></lastmod>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  <url>
    <loc><?= htmlspecialchars($baseUrl . '/refund.html', ENT_XML1) ?></loc>
    <lastmod><?= $today ?></lastmod>
    <changefreq>monthly</changefreq>
    <priority>0.4</priority>
  </url>
<?php
$propsFile = __DIR__ . '/api/data/properties.json';
if (file_exists($propsFile)) {
    $raw = file_get_contents($propsFile);
    $props = json_decode($raw, true);
    if (is_array($props)) {
        $nowTs = time();
        foreach ($props as $p) {
            $status = strtolower($p['status'] ?? 'active');
            if ($status !== 'active') continue;
            if (!empty($p['isUserPosted']) && !empty($p['postedDate'])) {
                $postedTs = strtotime($p['postedDate']);
                if ($postedTs !== false && ($nowTs - $postedTs) >= (20 * 86400)) {
                    continue;
                }
            }
            $id = $p['id'] ?? '';
            if (empty($id)) continue;
            $lastmod = !empty($p['postedDate']) ? gmdate('Y-m-d', strtotime($p['postedDate'])) : $today;
            $loc = $baseUrl . '/?property=' . rawurlencode((string)$id);
            echo "  <url>\n";
            echo "    <loc>" . htmlspecialchars($loc, ENT_XML1) . "</loc>\n";
            echo "    <lastmod>" . $lastmod . "</lastmod>\n";
            echo "    <changefreq>weekly</changefreq>\n";
            echo "    <priority>0.8</priority>\n";
            echo "  </url>\n";
        }
    }
}
?>
</urlset>
