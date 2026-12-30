# HTTPS

None of the containers speak HTTPS. Put a reverse proxy in front of them. The app, the bot and Atlantis' app only use encrypted addresses, or should.

With [Caddy](https://caddyserver.com), which gets certificates by itself, this is all of `Caddyfile`:

```
accounts.example.com {
    reverse_proxy 127.0.0.1:8090
}

cdn.example.com {
    reverse_proxy 127.0.0.1:8091
}

api.example.com {
    reverse_proxy 127.0.0.1:8092
}

bot.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

With nginx, each looks like this:

```nginx
server {
    listen 443 ssl;
    server_name api.example.com;
    ssl_certificate     /etc/letsencrypt/live/example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/example.com/privkey.pem;

    client_max_body_size 32m;

    location / {
        proxy_pass http://127.0.0.1:8092;
        proxy_set_header Host              $host;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

> [!IMPORTANT]
> nginx only allows 1 MB unless you change `client_max_body_size`. The Switchboard server needs **32 MB** for imports, and the CDN as much as the largest file in your collections.

If you use Cloudflare, don't let it show a challenge for these addresses: apps can't answer one.
