<?php

$publicPath = __DIR__.'/public';
$requestPath = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
$publicRoot = realpath($publicPath);

if (! is_string($requestPath) || $publicRoot === false) {
    throw new RuntimeException('Unable to resolve the PHP server request path.');
}

$requestPath = rawurldecode($requestPath);
$requestedFile = realpath($publicRoot.DIRECTORY_SEPARATOR.ltrim($requestPath, '/\\'));
$publicRootPrefix = rtrim($publicRoot, DIRECTORY_SEPARATOR).DIRECTORY_SEPARATOR;

if (
    $requestPath !== '/' &&
    $requestedFile !== false &&
    is_file($requestedFile) &&
    str_starts_with($requestedFile, $publicRootPrefix)
) {
    return false;
}

if (! chdir($publicPath)) {
    throw new RuntimeException('Unable to set the PHP server document root.');
}

require __DIR__.'/vendor/laravel/framework/src/Illuminate/Foundation/resources/server.php';
