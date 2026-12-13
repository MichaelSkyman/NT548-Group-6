# ---- Stage 1: build ra dist/ ----
FROM node:20-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

# ---- Stage 2: nginx phục vụ tĩnh, KHÔNG chạy bằng root ----
# Image nginx chính thức, tự cấu hình để chạy bằng user nginx (uid 101) và nghe cổng 8080
# (user thường không được bind cổng < 1024). Không dùng nginxinc/nginx-unprivileged vì
# image đó dừng ở 1.30.6, còn thiếu bản vá CRITICAL.
# Phiên bản nginx bị ghim trong image gốc (apk upgrade không đổi được): vá nginx = đổi tag.
FROM nginx:1.30.8-alpine-slim
# Vá các gói Alpine khác; bỏ dòng `user`, chuyển pid và thư mục tạm sang /tmp (rootfs chỉ đọc)
RUN apk upgrade --no-cache \
    && sed -i -e '/^user /d' -e 's#^pid .*#pid /tmp/nginx.pid;#' /etc/nginx/nginx.conf \
    && printf '%s_temp_path /tmp/%s_temp;\n' client_body client proxy proxy fastcgi fastcgi uwsgi uwsgi scgi scgi \
       > /etc/nginx/conf.d/00-temp-paths.conf
USER 101
COPY nginx.conf /etc/nginx/conf.d/default.conf
# Ngoài conf.d để nginx không tự nạp ở cấp http; nginx.conf include ở từng nơi cần.
COPY security-headers.conf /etc/nginx/security-headers.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
CMD ["nginx", "-g", "daemon off;"]
