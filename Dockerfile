#syntax=docker/dockerfile:1.15.0

# Versions
FROM dunglas/frankenphp:1.11-php8.5-alpine AS upstream

# ---------------------------------------------------------------------
# Base stage
# ---------------------------------------------------------------------
FROM upstream AS base

WORKDIR /app
ENV APP_ENV=production

RUN apk --no-cache add \
    openssh-client \
    acl \
    file \
    gettext \
    curl \
    gmp-dev \
    graphviz \
    ca-certificates \
    zlib-dev \
    libpng-dev \
    libjpeg-turbo-dev \
    freetype-dev \
    pkgconf \
    gcc \
    g++ \
    make \
    autoconf \
    nano \
  && update-ca-certificates

RUN --mount=type=bind,from=mlocati/php-extension-installer:2,source=/usr/bin/install-php-extensions,target=/usr/local/bin/install-php-extensions \
    install-php-extensions \
        @composer-2 \
        apcu \
        intl \
        opcache \
        zip \
        rdkafka \
        pcntl \
        memcached \
        gmp \
        bcmath \
        pdo_mysql \
        redis \
        gettext \
        gd \
    && docker-php-source delete \
    && apk del --no-cache ${PHPIZE_DEPS} ${BUILD_DEPENDS}

ENV COMPOSER_ALLOW_SUPERUSER=1

COPY --link .docker/php/conf.d/app.ini $PHP_INI_DIR/conf.d/
COPY --link --chmod=+x .docker/php/docker-php-entrypoint /usr/local/bin/docker-php-entrypoint

ENTRYPOINT ["docker-php-entrypoint"]

# ---------------------------------------------------------------------
# Development stage
# ---------------------------------------------------------------------
FROM base AS development

ENV APP_ENV=local XDEBUG_MODE=off

RUN mv "$PHP_INI_DIR/php.ini-development" "$PHP_INI_DIR/php.ini"

RUN --mount=type=bind,from=mlocati/php-extension-installer:2,source=/usr/bin/install-php-extensions,target=/usr/local/bin/install-php-extensions \
        install-php-extensions \
            xdebug

COPY --link .docker/php/conf.d/app.dev.ini $PHP_INI_DIR/conf.d/

# ✅ کپی کردن composer files
COPY --link composer.* ./

# ✅ نصب وابستگی‌ها بدون اجرای اسکریپت‌ها
RUN --mount=type=secret,id=composer_auth,dst=/app/auth.json \
    composer install --prefer-dist --no-progress --no-interaction --no-scripts

# ✅ کپی کردن کل سورس کد
COPY --link . ./

# ✅ اجرای اسکریپت‌ها بعد از کپی فایل‌ها
RUN composer dump-autoload && \
    composer run-script post-autoload-dump || true && \
    chmod +x artisan && \
    php artisan key:generate --force || true

# ✅ نصب Octane
RUN composer require laravel/octane --no-interaction --with-all-dependencies --no-scripts || true

# ✅ نصب FrankenPHP (اختیاری)
RUN php artisan octane:install --server=frankenphp --no-interaction || true

# ✅ CMD برای development
CMD ["php", "artisan", "octane:start", "--host=0.0.0.0", "--port=8000", "--server=frankenphp"]

# ---------------------------------------------------------------------
# Composer stage
# ---------------------------------------------------------------------
FROM composer:2 AS composer

WORKDIR /app

ENV COMPOSER_ALLOW_SUPERUSER=1
ENV COMPOSER_MEMORY_LIMIT=-1

COPY composer.json composer.lock ./

RUN --mount=type=secret,id=composer_auth,dst=/app/auth.json \
    composer install --prefer-dist --no-dev --no-autoloader --no-scripts --no-progress --ignore-platform-reqs

# ---------------------------------------------------------------------
# Production stage
# ---------------------------------------------------------------------
FROM base AS production

ENV APP_ENV=production

RUN mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"

COPY --link .docker/php/conf.d/app.prod.ini $PHP_INI_DIR/conf.d/

COPY --link composer.* ./

COPY --from=composer /app/vendor ./vendor/

COPY --link . ./

RUN rm -Rf .docker/ && \
    composer dump-autoload --classmap-authoritative --no-dev && \
    composer run-script --no-dev post-autoload-dump || true && \
    chmod +x artisan && \
    sync

CMD ["php", "artisan", "serve", "--host=0.0.0.0", "--port=8000"]
